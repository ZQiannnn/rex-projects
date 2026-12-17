import AppKit

extension Rex {
    // Only consume invalidations. The normal query still resolves foreground PIDs,
    // multiple status records and split panes using one consistent snapshot.
    static func affectsAgents(_ line:String) -> Bool {
        guard let row = try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? [String:Any] else { return false }
        switch row["type"] as? String {
        case "session_created","session_destroyed": return true
        case "session_event":
            guard let payload = row["payload"] as? [String:Any],
                  let event = payload["event"] as? [String:Any] else { return false }
            switch event["type"] as? String {
            case "block_event":
                guard let block = event["payload"] as? [String:Any],
                      block["creator_name"] as? String == "com.superlogical.terminal" else { return false }
                switch block["name"] as? String {
                case "program_status_changed","program_status_removed","child_exited","process_changed","title_changed": return true
                default: return false
                }
            case "window_created","window_closed","block_closed","window_transferred","window_label_changed": return true
            default: return false // Attaching a snapshot client also produces events.
            }
        default: return false
        }
    }

    func watchAgents(changed:@escaping @Sendable () async -> Void) async {
        while !Task.isCancelled {
            let started = ContinuousClock.now
            let stream = Process()
            stream.executableURL = URL(fileURLWithPath:executable)
            stream.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("REX_") }
            stream.environment?.merge(TailnetRoutes.shared.environment(host)) { _,new in new }
            stream.arguments = ["--autostart=false","--timeout","5s"] + (host.isEmpty ? [] : ["-S",host])
                + ["events","--all","--json"]
            let pipe = Pipe()
            stream.standardOutput = pipe
            stream.standardError = FileHandle.nullDevice
            stream.standardInput = FileHandle.nullDevice
            do {
                try stream.run()
                let observer = NotificationCenter.default.addObserver(forName:NSApplication.willTerminateNotification,object:nil,queue:nil) { _ in
                    if stream.isRunning { stream.interrupt() }
                }
                defer {
                    NotificationCenter.default.removeObserver(observer)
                    if stream.isRunning { stream.interrupt() }
                }
                try await withTaskCancellationHandler {
                    for try await line in pipe.fileHandleForReading.bytes.lines {
                        if Task.isCancelled { return }
                        if Self.affectsAgents(line) { await changed() }
                    }
                } onCancel: {
                    if stream.isRunning { stream.interrupt() }
                }
            } catch { /* The periodic snapshot stays active while the stream reconnects. */ }
            if Task.isCancelled { return }
            try? await Task.sleep(for:started.duration(to:.now) > .seconds(5) ? .seconds(1) : .seconds(5))
        }
    }
}
