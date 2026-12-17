import Foundation

/// Text as displayed by the terminal. A cell is not a UTF-16 offset, especially
/// after a Chinese label or an emoji. Never resolve a local file on hover.
struct TerminalLink: Equatable {
    let columns: Range<Int>
    let url: URL
    var isCodexLabel = false

    func segments(row:Int,columns:Int,rows:Int) -> [(row:Int,columns:Range<Int>)] {
        guard columns > 0, rows > 0 else { return [] }
        let start = max(0,row*columns+self.columns.lowerBound)
        let end = min(rows*columns,row*columns+self.columns.upperBound)
        guard end > start else { return [] }
        return (start/columns...(end-1)/columns).map { line in
            let offset = line*columns
            return (line,max(0,start-offset)..<min(columns,end-offset))
        }
    }

    private static let filename = #"[\p{L}\p{N}_.-]+\.(?:html?|md|markdown|mdown|txt|log|csv|json|yaml|yml|pdf|png|jpe?g|webp|gif|heic|docx?|xlsx?|pptx?)(?![\p{L}\p{N}_])"#
    private static let tokens = try! NSRegularExpression(pattern:
        #"(?i)(?<![\p{L}\p{N}_.~/\\-])(?:"([^"\n]+)"|'([^'\n]+)'|`([^`\n]+)`|((?:https?://|file:///|www\.|localhost:\d+|127\.0\.0\.1:\d+|(?:~|\.{1,2})?/(?!/)|[\p{L}\p{N}_.-]+/)(?:\\ |[^\s<>"'`，。；！？、：）】》”’])+|\#(filename)))"#)
    private static let location = try! NSRegularExpression(pattern:#"(?::\d+(?::\d+)?|#L\d+(?:-L\d+)?)$"#)

    // Bare API routes also start with a slash. Cache the Mac's root entries
    // once, without probing arbitrary paths or mounted shares on mouse moves.
    private static let rootNames = Set(((try? FileManager.default.contentsOfDirectory(atPath:"/")) ?? [])
        .map { $0.lowercased() })

    static func target(_ value:String, local:Bool, directory:String?) -> URL? {
        guard !value.isEmpty, !value.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) else { return nil }
        let lower = value.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") ||
            lower.hasPrefix("localhost:") || lower.hasPrefix("127.0.0.1:") {
            let prefix = lower.hasPrefix("www.") ? "https://" : lower.hasPrefix("http") ? "" : "http://"
            guard let url = URL(string:prefix+value), ["http","https"].contains(url.scheme?.lowercased()),
                  url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
            return url
        }
        guard local else { return nil }
        if lower.hasPrefix("file:///"), let url = URL(string:value), url.isFileURL, (url.host ?? "").isEmpty {
            return url
        }
        guard !value.contains("://"), !value.hasPrefix("//"),
              value.contains("/") || lower.range(of:"^"+filename+"$",options:.regularExpression) != nil else { return nil }
        let path = location.stringByReplacingMatches(in:value,range:NSRange(value.startIndex...,in:value),withTemplate:"")
            .replacingOccurrences(of:"\\ ",with:" ")
        if path.hasPrefix("/tmp/") || path.hasPrefix("/var/") {
            return URL(fileURLWithPath:"/private"+path,isDirectory:false)
        }
        if path.hasPrefix("/") {
            let root = path.dropFirst().prefix { $0 != "/" }
            guard rootNames.contains(root.lowercased()) else { return nil }
            return URL(fileURLWithPath:path,isDirectory:false)
        }
        if path.hasPrefix("~/") { return URL(fileURLWithPath:NSHomeDirectory()+path.dropFirst(),isDirectory:false) }
        guard let directory, directory.hasPrefix("/"), !path.hasPrefix("~") else { return nil }
        return URL(fileURLWithPath:directory+"/"+path,isDirectory:false).standardizedFileURL
    }

    private static func width(_ text:Substring) -> Int {
        text.reduce(0) { sum, glyph in
            if glyph.isASCII { return sum + 1 }
            let cells = glyph.unicodeScalars.map { Int(wcwidth(wchar_t($0.value))) }.max() ?? 1
            return sum + (glyph.unicodeScalars.contains("\u{FE0F}") ? 2 : max(1,cells))
        }
    }

    static func links(in viewport:String,row:Int,columns:Int,local:Bool,directory:String?,labels:[String:URL] = [:]) -> [Self] {
        let lines = viewport.split(separator:"\n",omittingEmptySubsequences:false)
        guard lines.indices.contains(row), !lines[row].isEmpty else { return [] }
        // Use a thread-local locale: CLI launches can inherit the C locale.
        let locale = newlocale(LC_CTYPE_MASK,"UTF-8",nil)
        let previous = uselocale(locale)
        defer { uselocale(previous); if let locale { freelocale(locale) } }
        var first = row, last = row
        if columns > 0 {
            func joined(_ index:Int) -> Bool {
                guard index+1 < lines.count, lines[index+1].first?.isWhitespace == false,
                      lines[index].last?.isWhitespace == false else { return false }
                return width(lines[index]) == columns
            }
            while first > 0 && row-first < 8 && joined(first-1) { first -= 1 }
            while last-row < 8 && joined(last) { last += 1 }
        }
        let text = lines[first...last].joined()
        guard !labels.isEmpty || text.contains("/") || text.contains(":") || text.contains(".") else { return [] }
        let offset = (row-first)*columns
        var result = [Self]()
        if local {
            for (label,url) in labels where !label.isEmpty && text.contains(label) {
                var cursor = text.startIndex
                while let range = text.range(of:label,range:cursor..<text.endIndex) {
                    cursor = range.upperBound
                    let start = width(text[..<range.lowerBound])-offset
                    let end = start+width(text[range])
                    if end > 0 && (columns == 0 || start < columns) {
                        result.append(Self(columns:start..<end,url:url,isCodexLabel:true))
                    }
                }
            }
            result.sort { $0.columns.count > $1.columns.count }
        }
        for match in tokens.matches(in:text,range:NSRange(text.startIndex...,in:text)) {
            guard let index = (1...4).first(where:{match.range(at:$0).location != NSNotFound}),
                  let range = Range(match.range(at:index),in:text) else { continue }
            var value = text[range]
            if index == 4 {
                while let end = value.last, ".,;!?：:]}".contains(end) ||
                        (end == ")" && value.filter({$0 == ")"}).count > value.filter({$0 == "("}).count) {
                    value = value.dropLast()
                }
            }
            guard let url = target(String(value),local:local,directory:directory) else { continue }
            let start = width(text[..<range.lowerBound])-offset
            let end = start+width(value)
            if end > 0 && (columns == 0 || start < columns) {
                result.append(Self(columns:start..<end,url:url))
            }
        }
        return result
    }
}
