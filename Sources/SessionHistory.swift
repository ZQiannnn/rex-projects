import Foundation
import SQLite3

struct SavedSession: Identifiable, Equatable {
    let id: UUID
    let agent, path, title: String
    let updated: Date
    private(set) var transcriptURL: URL?
    private(set) var isCodexBase = false
    private(set) var isCodexFork = false

    static func removalTitle(_ items:[Self]) -> String {
        guard items.contains(where:{ $0.isCodexBase }) else { return L("删除") }
        return items.allSatisfy(\.isCodexBase) ? L("归档") : L("归档并删除")
    }

    var historyAction:String { isCodexBase ? L("归档原会话") : L("删除历史会话") }
    var historyIcon:String { isCodexBase ? "archivebox" : "trash" }
    var historyAgent:String {
        if isCodexBase { return agent + " · " + L("原会话") }
        return isCodexFork ? agent + " · Fork" : agent
    }

    var launch: Launch { agent == "Pi" ? .pi : agent == "Claude" ? .resume : .codexResume }

    // Index only local projects. No transcript data is stored in the app's files.
    static func read(paths:Set<String>, home:URL = FileManager.default.homeDirectoryForCurrentUser) -> [Self] {
        load(paths:paths,home:home,previous:[]).sessions
    }

    // Only display refreshes may reuse old rows. A successful empty query
    // clears the list, and destructive actions always call read without a cache.
    static func load(paths:Set<String>,home:URL = FileManager.default.homeDirectoryForCurrentUser,
                     previous:[Self]) -> (sessions:[Self],retryCodex:Bool) {
        guard !paths.isEmpty else { return ([],false) }
        let fm = FileManager.default
        let index = home.appendingPathComponent(".codex/state_5.sqlite")
        let fresh = fm.fileExists(atPath:index.path) ? codex(index,paths,lineage:true) : []
        var result = fresh ?? previous.filter { $0.agent == "Codex" && paths.contains($0.path) }
        for (agent, folder) in [("Claude", ".claude/projects"), ("Pi", ".pi/agent/sessions")] {
            let root = home.appendingPathComponent(folder)
            let dirs = (try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)) ?? []
            for dir in dirs {
                let files = (try? fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:[.contentModificationDateKey,.isRegularFileKey,.isSymbolicLinkKey])) ?? []
                for file in files where file.pathExtension == "jsonl" {
                    if Task.isCancelled { return ([],false) }
                    guard let values = try? file.resourceValues(forKeys:[.contentModificationDateKey,.isRegularFileKey,.isSymbolicLinkKey]),
                          values.isRegularFile == true, values.isSymbolicLink != true,
                          let updated = values.contentModificationDate,
                          let row = try? transcript(file,agent,updated,paths) else { continue }
                    result.append(row)
                }
            }
        }
        var seen = Set<UUID>()
        return (result.sorted { $0.updated > $1.updated }.filter { seen.insert($0.id).inserted }, fresh == nil)
    }

    private static func codex(_ file:URL,_ paths:Set<String>,lineage:Bool = false) -> [Self]? {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file.path,&db,SQLITE_OPEN_READONLY,nil) == SQLITE_OK else { return nil }
        sqlite3_busy_timeout(db,750)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        for title in ["coalesce(nullif(name,''),title)", "title"] {
            let sql = "SELECT id,cwd,substr(\(title),1,240),updated_at FROM threads WHERE archived=0 AND source IN ('cli','vscode')"
            let status = sqlite3_prepare_v2(db,sql,-1,&statement,nil)
            if status == SQLITE_OK { break }
            if status != SQLITE_ERROR { return nil }
        }
        guard let statement else { return nil }
        var rows = [Self]()
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW, !Task.isCancelled else { return nil }
            guard let cwd = sqlite3_column_text(statement,1) else { continue }
            let path = String(cString:cwd)
            guard paths.contains(path), let raw = sqlite3_column_text(statement,0),
                  let id = UUID(uuidString:String(cString:raw)), let title = sqlite3_column_text(statement,2),
                  let text = headline(String(cString:title)) else { continue }
            rows.append(Self(id:id,agent:"Codex",path:path,title:text,
                             updated:Date(timeIntervalSince1970:sqlite3_column_double(statement,3))))
        }
        if lineage && !rows.isEmpty {
            let links = codexLinks(db,root:file.deletingLastPathComponent())
            let bases = Set(links.values)
            for i in rows.indices {
                rows[i].isCodexBase = bases.contains(rows[i].id)
                rows[i].isCodexFork = links[rows[i].id] != nil
            }
        }
        return rows
    }

    // Only shared history_base data prevents deletion. A self-contained fork
    // with forked_from_id alone does not depend on the original transcript.
    private static func codexLinks(_ db:OpaquePointer?,root:URL) -> [UUID:UUID] {
        var query:OpaquePointer?
        defer { sqlite3_finalize(query) }
        guard sqlite3_prepare_v2(db,"SELECT id,rollout_path FROM threads WHERE history_mode='paginated'",-1,&query,nil) == SQLITE_OK else { return [:] }
        let folders = ["sessions","archived_sessions"].map { root.appendingPathComponent($0).standardizedFileURL.path + "/" }
        var links = [UUID:UUID]()
        while sqlite3_step(query) == SQLITE_ROW {
            if Task.isCancelled { return [:] }
            guard let raw = sqlite3_column_text(query,0), let id = UUID(uuidString:String(cString:raw)),
                  let path = sqlite3_column_text(query,1) else { continue }
            let url = URL(fileURLWithPath:String(cString:path),isDirectory:false).standardizedFileURL
            guard folders.contains(where:url.path.hasPrefix), url.pathExtension == "jsonl",
                  let attrs = try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]),
                  attrs.isRegularFile == true, attrs.isSymbolicLink != true,
                  let handle = try? FileHandle(forReadingFrom:url) else { continue }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount:131072),
                  let end = data.firstIndex(of:10) else { continue }
            let line = data.prefix(upTo:end)
            guard line.range(of:Data("\"history_base\"".utf8)) != nil,
                  let row = try? JSONSerialization.jsonObject(with:line) as? [String:Any],
                  row["type"] as? String == "session_meta", let meta = row["payload"] as? [String:Any],
                  let child = meta["id"] as? String, UUID(uuidString:child) == id,
                  let base = meta["history_base"] as? [String:Any], let value = base["thread_id"] as? String,
                  let parent = UUID(uuidString:value), parent != id else { continue }
            links[id] = parent
        }
        return links
    }

    private static func headline(_ raw:String?) -> String? {
        guard let line = raw?.split(whereSeparator:\.isNewline).first else { return nil }
        let text = line.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty, !text.hasPrefix("<") else { return nil }
        return String(text.prefix(120))
    }

    private static func transcript(_ file:URL,_ agent:String,_ updated:Date,_ paths:Set<String>) throws -> Self? {
        let handle = try FileHandle(forReadingFrom:file)
        defer { try? handle.close() }
        // Large transcripts need only the header and recent renames.
        let size = try handle.seekToEnd()
        let limit = 65536
        try handle.seek(toOffset:0)
        var data = try handle.read(upToCount:limit) ?? Data()
        if size > limit {
            try handle.seek(toOffset:max(UInt64(limit),size - UInt64(limit)))
            if size > limit * 2 { data.append(10) }
            data.append(try handle.read(upToCount:limit) ?? Data())
        }
        var path:String?, id:UUID?, name:String?, generated:String?, prompt:String?
        for line in data.split(separator:10) {
            guard let row = try? JSONSerialization.jsonObject(with:line) as? [String:Any],
                  let kind = row["type"] as? String else { continue }
            if kind == "session" && agent == "Pi" {
                path = row["cwd"] as? String
                id = UUID(uuidString:row["id"] as? String ?? "")
            } else if kind == "user" && agent == "Claude" && path == nil {
                path = row["cwd"] as? String
                id = UUID(uuidString:row["sessionId"] as? String ?? "")
            }
            if let path, !paths.contains(path) { return nil }
            if kind == "custom-title" { name = headline(row["customTitle"] as? String) }
            if kind == "session_info" { name = headline(row["name"] as? String) }
            if kind == "ai-title" { generated = headline(row["aiTitle"] as? String) }
            guard prompt == nil, kind == "user" || kind == "message", row["isMeta"] as? Bool != true,
                  let message = row["message"] as? [String:Any], message["role"] as? String == "user" else { continue }
            let parts = message["content"] as? [[String:Any]]
            prompt = headline(message["content"] as? String ?? parts?.first { $0["type"] as? String == "text" }?["text"] as? String)
        }
        guard let path, let id, let title = name ?? generated ?? prompt else { return nil }
        return Self(id:id,agent:agent,path:path,title:title,updated:updated,transcriptURL:file)
    }

    // Resolve again after confirmation. A title is never a deletion key.
    func deleteOriginal(home:URL = FileManager.default.homeDirectoryForCurrentUser,
                        trash:(URL) throws -> URL? = SavedSession.moveToTrash) throws {
        if agent == "Codex" {
            guard !isCodexBase else { throw CocoaError(.fileWriteNoPermission) }
            try changeCodex(home:home,archive:false)
            return
        }
        let fm = FileManager.default
        let root = home.appendingPathComponent(agent == "Claude" ? ".claude/projects" : ".pi/agent/sessions")
        guard ["Claude","Pi"].contains(agent), let original = transcriptURL else { throw CocoaError(.fileReadInvalidFileName) }
        // URLs from contentsOfDirectory cache their prefetched modification date.
        // Read fresh metadata, including after an atomic replacement.
        let file = URL(fileURLWithPath:original.path,isDirectory:false)
        guard file.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path,
              file.resolvingSymlinksInPath().path == file.standardizedFileURL.path,
              try file.deletingLastPathComponent().resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true,
              file.pathExtension == "jsonl" else { throw CocoaError(.fileReadInvalidFileName) }
        let info = try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.contentModificationDateKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, info.contentModificationDate == updated,
              try Self.transcript(file,agent,updated,[path]) == self else { throw CocoaError(.fileReadCorruptFile) }
        if agent == "Claude" || agent == "Pi" {
            let registrations = home.appendingPathComponent(agent == "Pi" ? Snapshot.piRegistry : ".claude/sessions")
            if fm.fileExists(atPath:registrations.path) {
                struct Registration: Decodable { let pid:Int32; let sessionId:UUID }
                for url in try fm.contentsOfDirectory(at:registrations,includingPropertiesForKeys:nil) where url.pathExtension == "json" {
                    guard let pid = Int32(url.deletingPathExtension().lastPathComponent), pid > 0, getpgid(pid) > 0,
                          let record = try? JSONDecoder().decode(Registration.self,from:Data(contentsOf:url)),
                          record.pid == pid else { continue }
                    if record.sessionId == id { throw CocoaError(.fileWriteNoPermission) }
                }
            }
        }
        // Claude keeps this session's subagent transcripts and tool outputs beside it.
        let companion = file.deletingPathExtension()
        var trashed:URL?
        if agent == "Claude", UUID(uuidString:companion.lastPathComponent) == id,
           fm.fileExists(atPath:companion.path) {
            let attrs = try companion.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
            guard attrs.isDirectory == true, attrs.isSymbolicLink != true else { throw CocoaError(.fileReadInvalidFileName) }
            trashed = try trash(companion)
        }
        do { _ = try trash(file) }
        catch {
            if let trashed { try fm.moveItem(at:trashed,to:companion) }
            throw error
        }
    }

    private static func moveToTrash(_ file:URL) throws -> URL? {
        var destination:NSURL?
        try FileManager.default.trashItem(at:file,resultingItemURL:&destination)
        return destination as URL?
    }

    func archiveBase(home:URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        guard agent == "Codex", isCodexBase else { throw CocoaError(.featureUnsupported) }
        try changeCodex(home:home,archive:true)
    }

    private func changeCodex(home:URL,archive:Bool) throws {
        let root = home.appendingPathComponent(".codex")
        // The CLI owns the rollout, writer lock and SQLite projections. Never
        // edit its tables or fall back to removing a rollout by filename.
        let dirs = ["/usr/local/bin","/opt/homebrew/bin",home.path + "/.local/bin","/usr/bin"]
        guard let binary = dirs.map({ $0 + "/codex" }).first(where:FileManager.default.isExecutableFile(atPath:)),
              Self.codex(root.appendingPathComponent("state_5.sqlite"),[path])?.contains(where:{
                  $0.id == id && $0.updated == updated && $0.title == title
              }) == true else {
            throw CocoaError(.fileNoSuchFile)
        }
        let args = ["PATH=" + dirs.joined(separator:":") + ":/bin","CODEX_HOME=" + root.path,
                    "CODEX_SQLITE_HOME=" + root.path,binary,"--no-daemon",archive ? "archive" : "delete"]
        if archive {
            _ = try Command.run("/usr/bin/env",args + [id.uuidString.lowercased()],timeout:30)
            return
        }
        let help = try Command.run("/usr/bin/env",args + ["--help"])
        guard String(decoding:help,as:UTF8.self).contains("--force") else { throw CocoaError(.featureUnsupported) }
        _ = try Command.run("/usr/bin/env",args + ["--force",id.uuidString.lowercased()],timeout:30)
    }
}

// No local transcript URL is accepted from a remote host.
struct RemoteHistory: Decodable, Equatable {
    struct Row:Decodable,Equatable {
        let id:UUID
        let agent,path,title:String
        let updated:Double
    }
    let rows:[Row]
    let live:[String:UUID]

    var sessions:[SavedSession] {
        var seen = Set<UUID>()
        return rows.compactMap { row in
            guard ["Claude","Codex","Pi"].contains(row.agent), !row.title.isEmpty,
                  seen.insert(row.id).inserted else { return nil }
            return SavedSession(id:row.id,agent:row.agent,path:row.path,title:row.title,
                                updated:Date(timeIntervalSince1970:row.updated))
        }
    }

    func identify(_ snapshot:inout Snapshot) {
        guard var sessions = snapshot.sessions else { return }
        for i in sessions.indices {
            guard var tabs = sessions[i].tabs else { continue }
            for j in tabs.indices {
                tabs[j].claudeSessions = tabs[j].claudePIDs?.compactMapValues { live["Claude:" + String($0)] }
                tabs[j].codexSessions = tabs[j].codexPIDs?.compactMapValues { live["Codex:" + String($0)] }
                tabs[j].piSessions = tabs[j].piPIDs?.compactMapValues { live["Pi:" + String($0)] }
            }
            sessions[i].tabs = tabs
        }
        snapshot.sessions = sessions
    }

    static func read(_ rex:Rex, resources:URL = Bundle.main.resourceURL!, liveOnly:Bool = false) throws -> Self {
        struct Reply:Decodable { let data:Data }
        guard !rex.host.isEmpty else { throw Problem(L("未指定会话")) }
        let script = try String(contentsOf:resources.appendingPathComponent("remote-history.lua"),encoding:.utf8)
        let reader = try String(contentsOf:resources.appendingPathComponent("remote-history.py"),encoding:.utf8)
        let args = String(decoding:try JSONEncoder().encode(["reader":reader,"mode":liveOnly ? "live" : "all"]),as:UTF8.self)
        let data = try rex.run(["do","-e",script,"--args",args,"--json"])
        let payload = try JSONDecoder().decode(Reply.self,from:data)
        return try JSONDecoder().decode(Self.self,from:payload.data)
    }
}

extension Snapshot {
    var agentProcesses:[String:Int32] {
        var result = [String:Int32]()
        for tab in (sessions ?? []).flatMap({ $0.tabs ?? [] }) {
            for (id,agent) in tab.liveAgents ?? [:] {
                result[agent + "|" + id] = tab.claudePIDs?[id] ?? tab.codexPIDs?[id] ?? tab.piPIDs?[id] ?? 0
            }
        }
        return result
    }
}

// Some Codex TUI versions paint Markdown labels without OSC 8. Only use
// assistant-authored links in the rollout for this pane's verified writer.
struct CodexHTMLLinks {
    private var offset:UInt64 = 0
    private var targets = [String:Set<URL>]()
    private static let pattern = try! NSRegularExpression(
        pattern:#"(?i)(?<!!)\[([^\[\]\r\n]{1,160})\]\(<?((?:[^\r\n()<>]|\([^\r\n()]*\))+?\.html?)>?\)"#)
    private static let limit:UInt64 = 8*1024*1024

    static func rollout(_ id:UUID,home:URL = Catalog.home) -> URL? {
        let root = home.appendingPathComponent(".codex")
        var db:OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(root.appendingPathComponent("state_5.sqlite").path,&db,SQLITE_OPEN_READONLY,nil) == SQLITE_OK else { return nil }
        var stmt:OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let key = id.uuidString.lowercased()
        guard sqlite3_prepare_v2(db,"SELECT rollout_path FROM threads WHERE id=?",-1,&stmt,nil) == SQLITE_OK else { return nil }
        return key.withCString { raw -> URL? in
            guard sqlite3_bind_text(stmt,1,raw,-1,nil) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_ROW,
                  let path = sqlite3_column_text(stmt,0) else { return nil }
            let url = URL(fileURLWithPath:String(cString:path)).resolvingSymlinksInPath()
            guard url.path.hasPrefix(root.appendingPathComponent("sessions").resolvingSymlinksInPath().path + "/"),
                  url.lastPathComponent.hasSuffix(key+".jsonl") else { return nil }
            return url
        }
    }

    mutating func refresh(_ file:URL,directory:String?) -> [String:URL]? {
        // A retained Foundation URL caches its first size across append operations.
        var file = file
        file.removeAllCachedResourceValues()
        guard let attrs = try? file.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey]),
              attrs.isRegularFile == true, attrs.isSymbolicLink != true, let bytes = attrs.fileSize,
              UInt64(bytes) != offset, let reader = try? FileHandle(forReadingFrom:file) else { return nil }
        defer { try? reader.close() }
        let size = UInt64(bytes)
        if size < offset { targets.removeAll(); offset = 0 }
        if size-offset > Self.limit { offset = size-Self.limit }
        guard (try? reader.seek(toOffset:offset)) != nil,
              let data = try? reader.read(upToCount:Int(Self.limit)),
              let end = data.lastIndex(of:10) else { return nil }
        offset += UInt64(end + 1)
        for line in data[..<end].split(separator:10) {
            if Task.isCancelled { return nil }
            guard line.count < 1024*1024, line.range(of:Data("output_text".utf8)) != nil,
                  let event = try? JSONSerialization.jsonObject(with:line) as? [String:Any],
                  event["type"] as? String == "response_item",
                  let message = event["payload"] as? [String:Any],
                  message["type"] as? String == "message", message["role"] as? String == "assistant",
                  let content = message["content"] as? [[String:Any]] else { continue }
            for part in content where part["type"] as? String == "output_text" {
                guard let text = part["text"] as? String, text.localizedCaseInsensitiveContains(".htm") else { continue }
                for match in Self.pattern.matches(in:text,range:NSRange(text.startIndex...,in:text)) {
                    guard let label = Range(match.range(at:1),in:text), let path = Range(match.range(at:2),in:text) else { continue }
                    let raw = String(text[path])
                    let value = raw.lowercased().hasPrefix("file:") ? raw : raw.removingPercentEncoding ?? raw
                    guard let url = TerminalLink.target(value,local:true,directory:directory), url.isFileURL,
                          ["htm","html"].contains(url.pathExtension.lowercased()) else { continue }
                    targets[String(text[label]),default:[]].insert(url.standardizedFileURL)
                }
            }
        }
        return targets.compactMapValues { $0.count == 1 ? $0.first : nil }
    }
}
