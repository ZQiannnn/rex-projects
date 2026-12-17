import SwiftUI

struct MarkdownDocument {
    let source: String
    struct Block: Identifiable {
        let id: Int
        let text: AttributedString
        let kind: PresentationIntent.Kind
        var marker: String?
        var depth = 0
        var quote = false
        var table = [[AttributedString]]()
    }
    private(set) var blocks = [Block]()

    init(url:URL) throws {
        source = try String(contentsOf:url,encoding:.utf8)
        let parsed = try AttributedString(markdown:source,baseURL:url.deletingLastPathComponent())
        var previousItem: Int?
        var previousRow: Int?
        for (intent,range) in parsed.runs[\.presentationIntent] {
            guard let parts = intent?.components, let first = parts.first else { continue }
            var text = AttributedString(parsed[range])
            text.presentationIntent = nil
            if case let .tableCell(column) = first.kind, parts.count >= 3 {
                let table = parts[2], row = parts[1]
                if blocks.last?.id != table.identity {
                    blocks.append(Block(id:table.identity,text:"",kind:table.kind))
                }
                let i = blocks.count-1
                if previousRow != row.identity {
                    blocks[i].table.append([])
                    previousRow = row.identity
                }
                let j = blocks[i].table.count-1
                while blocks[i].table[j].count < column { blocks[i].table[j].append("") }
                blocks[i].table[j].append(text)
                continue
            }
            var block = Block(id:first.identity,text:text,kind:first.kind)
            for (index,part) in parts.enumerated() {
                if case .blockQuote = part.kind { block.quote = true }
                if case let .listItem(ordinal) = part.kind {
                    if block.depth == 0, previousItem != part.identity {
                        if index+1 < parts.count, case .orderedList = parts[index+1].kind {
                            block.marker = "\(ordinal)."
                        } else { block.marker = "•" }
                        previousItem = part.identity
                    }
                    block.depth += 1
                }
            }
            blocks.append(block)
        }
    }
}

struct MarkdownPreview: View {
    let document: MarkdownDocument
    let source: Bool
    var body: some View {
        ScrollView {
            if source {
                Text(verbatim:document.source).font(.system(size:13,design:.monospaced))
                    .frame(maxWidth:.infinity,alignment:.leading).padding(20)
            } else {
                LazyVStack(alignment:.leading,spacing:0) {
                    ForEach(document.blocks) { block in
                        HStack(alignment:.top,spacing:10) {
                            if block.quote { RoundedRectangle(cornerRadius:2).fill(Ink.mint).frame(width:3) }
                            if block.depth > 0 {
                                Text(block.marker ?? "").foregroundStyle(Ink.mint)
                                    .frame(width:24,alignment:.trailing)
                            }
                            content(block)
                        }.padding(.leading,CGFloat(max(0,block.depth-1))*22)
                            .padding(.vertical,block.depth > 0 ? 3 : 8)
                    }
                }.font(.system(size:15)).lineSpacing(4).frame(maxWidth:850)
                    .padding(.horizontal,36).padding(.vertical,18).frame(maxWidth:.infinity)
            }
        }.id(source).textSelection(.enabled).tint(Ink.mint).background(Ink.pane)
            .environment(\.openURL,OpenURLAction { url in
                if url.isFileURL, (url.host ?? "").isEmpty {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                    return .handled
                }
                guard ["https","http"].contains(url.scheme?.lowercased()), url.host != nil,
                      url.user == nil, url.password == nil else { return .discarded }
                return .systemAction
            })
    }

    @ViewBuilder private func content(_ block:MarkdownDocument.Block) -> some View {
        switch block.kind {
        case .header(let level):
            Text(block.text).font(.system(size:level == 1 ? 28 : level == 2 ? 22 : 17,weight:.semibold))
                .padding(.top,7)
        case .thematicBreak: Divider()
        case .codeBlock:
            ScrollView(.horizontal) {
                Text(verbatim:String(block.text.characters).trimmingCharacters(in:.newlines))
                    .font(.system(size:13,design:.monospaced)).padding(14)
            }.background(Ink.rail,in:RoundedRectangle(cornerRadius:8))
        case .table:
            ScrollView(.horizontal) {
                Grid(alignment:.leading,horizontalSpacing:0,verticalSpacing:0) {
                    ForEach(block.table.indices,id:\.self) { row in
                        GridRow {
                            ForEach(block.table[row].indices,id:\.self) { column in
                                Text(block.table[row][column]).fontWeight(row == 0 ? .semibold : .regular)
                                    .padding(.horizontal,14).padding(.vertical,8)
                                    .frame(maxWidth:.infinity,alignment:.leading)
                            }
                        }.background(row == 0 ? Ink.mint.opacity(0.12) : Ink.rail.opacity(row%2 == 0 ? 0.8 : 0.4))
                    }
                }.clipShape(RoundedRectangle(cornerRadius:7))
            }
        default:
            Text(block.text).foregroundStyle(block.quote ? .secondary : .primary)
        }
    }
}
