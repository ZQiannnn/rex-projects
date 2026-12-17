import Foundation

@main struct AgentEventCheck {
    actor Probe {
        var states: [String] = []
        func read(_ rex:Rex, session:String) {
            guard let snapshot = try? rex.snapshot(),
                  let tab = snapshot.sessions?.first(where: { $0.id == session })?.tabs?.first,
                  tab.agent == "Codex", !tab.stamp.isEmpty, states.last != tab.state else { return }
            states.append(tab.state)
        }
    }

    static func main() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let socket = env["REX_TEST_SOCKET"], socket.hasPrefix("/tmp/rexp."),
              let binary = env["REX_TEST_BINARY"] else { throw Problem("Only run against an isolated server") }
        let rex = Rex(socket,executable:binary)
        let ignored = #"{"type":"session_event","payload":{"event":{"type":"client_connected"}}}"#
        precondition(!Rex.affectsAgents(ignored))
        precondition(!Rex.affectsAgents("bad-json"))
        let response = try rex.run(["new","AgentsQA","--window","Terminal","--json","--shell=none","--","/bin/zsh","-fi"])
        let session = try JSONSerialization.jsonObject(with:response) as! [String:Any]
        let id = session["session_id"] as! String
        let windows = session["initial_windows"] as! [[String:Any]]
        let block = (windows[0]["block_ids"] as! [String])[0]
        defer { _ = try? rex.run(["kill",id]) }
        let probe = Probe()
        let stream = Task {
            await rex.watchAgents {
                await probe.read(rex,session:id)
            }
        }
        defer { stream.cancel() }
        try await Task.sleep(for:.milliseconds(400))
        let script = #"/bin/zsh -fc 'for step in idle working blocked working done; do printf "\033]7501;state=%s:app=codex\007" "$step"; sleep 0.65; done'"#
        try rex.run(["block","send","-s",id,"-b",block,script + "\r"])
        for _ in 0..<100 {
            if await probe.states.last == "done" { break }
            try await Task.sleep(for:.milliseconds(50))
        }
        stream.cancel()
        await stream.value
        let seen = await probe.states
        guard seen == ["idle","working","blocked","working","done"] else { throw Problem("Unexpected agent events \(seen)") }
        print("PASS live Codex status updates and event stream cancellation")
    }
}
