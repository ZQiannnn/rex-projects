import Foundation
import SQLite3

struct SavedSession: Identifiable, Equatable {
    let id: UUID
    let agent, path, title: String
    let updated: Date

    var launch: Launch { agent == "Pi" ? .pi : agent == "Claude" ? .resume : .codexResume }

    // Index only local projects. No transcript data is stored in the app's files.
    static func read(paths:Set<String>, home:URL = FileManager.default.homeDirectoryForCurrentUser) -> [Self] {
        guard !paths.isEmpty else { return [] }
        var result = codex(home.appendingPathComponent(".codex/state_5.sqlite"), paths)
        let fm = FileManager.default
        for (agent, folder) in [("Claude", ".claude/projects"), ("Pi", ".pi/agent/sessions")] {
            let root = home.appendingPathComponent(folder)
            let dirs = (try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)) ?? []
            for dir in dirs {
                let files = (try? fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:[.contentModificationDateKey,.isRegularFileKey,.isSymbolicLinkKey])) ?? []
                for file in files where file.pathExtension == "jsonl" {
                    if Task.isCancelled { return [] }
                    guard let values = try? file.resourceValues(forKeys:[.contentModificationDateKey,.isRegularFileKey,.isSymbolicLinkKey]),
                          values.isRegularFile == true, values.isSymbolicLink != true,
                          let updated = values.contentModificationDate,
                          let row = try? transcript(file,agent,updated,paths) else { continue }
                    result.append(row)
                }
            }
        }
        var seen = Set<UUID>()
        return result.sorted { $0.updated > $1.updated }.filter { seen.insert($0.id).inserted }
    }

    private static func codex(_ file:URL,_ paths:Set<String>) -> [Self] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file.path,&db,SQLITE_OPEN_READONLY,nil) == SQLITE_OK else { return [] }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        for title in ["coalesce(nullif(name,''),title)", "title"] {
            let sql = "SELECT id,cwd,substr(\(title),1,240),updated_at FROM threads WHERE archived=0 AND source IN ('cli','vscode')"
            if sqlite3_prepare_v2(db,sql,-1,&statement,nil) == SQLITE_OK { break }
        }
        guard let statement else { return [] }
        var rows = [Self]()
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let cwd = sqlite3_column_text(statement,1) else { continue }
            let path = String(cString:cwd)
            guard paths.contains(path), let raw = sqlite3_column_text(statement,0),
                  let id = UUID(uuidString:String(cString:raw)), let title = sqlite3_column_text(statement,2),
                  let text = headline(String(cString:title)) else { continue }
            rows.append(Self(id:id,agent:"Codex",path:path,title:text,
                             updated:Date(timeIntervalSince1970:sqlite3_column_double(statement,3))))
        }
        return rows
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
        return Self(id:id,agent:agent,path:path,title:title,updated:updated)
    }
}
