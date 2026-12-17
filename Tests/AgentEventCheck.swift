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
        let project = Project(path:"/tmp/AgentsQA",name:"AgentsQA")
        let response = try rex.run(["new",project.label(in:[project]),"--window","Terminal","--json","--shell=none","--","/bin/zsh","-fi"])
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

        // Pi may replace its program message with an error after a request.
        // The independent OSC title must survive both records.
        let pi = #"/bin/zsh -fc 'printf "\033]0;π · Pi task\007\033]7501;state=working:app=pi\007"; sleep 1; printf "\033]7501;state=error:app=pi:msg=ZXJyb3I=\007"; sleep 1; :'"#
        try rex.run(["block","send","-s",id,"-b",block,pi + "\r"])
        var piStates = [String]()
        for _ in 0..<50 {
            try await Task.sleep(for:.milliseconds(65))
            guard let tab = try rex.snapshot().sessions?.first(where: { $0.id == id })?.tabs?.first,
                  tab.foregroundAgent() == "Pi", let status = tab.reports?[block],
                  piStates.last != status.state else { continue }
            guard tab.topic(in:block) == "Pi task", tab.agentWorking() == (status.state == "working") else {
                throw Problem("Pi title or loading mismatch")
            }
            piStates.append(status.state)
            if status.state == "error" { break }
        }
        guard piStates == ["working","error"] else { throw Problem("Unexpected Pi events \(piStates)") }
        print("PASS Pi working and error records retain the terminal title")

        let suite = "RexTitleTest-" + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        func raw() throws -> Snapshot {
            try JSONDecoder().decode(Snapshot.self,from:rex.run(["do","-e",Rex.query,"--json"]))
        }
        func checkLabel(_ label:String) throws {
            guard try raw().session(project)?.tabs?.first?.serverLabel == label else {
                throw Problem("Unexpected shared window label, expected \(label)")
            }
        }
        var current = try raw()
        guard let window = current.session(project)?.tabs?.first?.id else { throw Problem("Missing test window") }
        rex.reconcileTitles(&current,projects:[],defaults:defaults)
        try checkLabel("Terminal")
        rex.reconcileTitles(&current,projects:[project],defaults:defaults)
        try checkLabel("Pi task")
        current = try raw()
        let index = current.sessions!.firstIndex { $0.id == id }!
        current.sessions![index].tabs![0].reports?[block] = .init(state:"working",stamp:"",task:"⠧ Updated\nprivate")
        rex.reconcileTitles(&current,projects:[project],defaults:defaults)
        try checkLabel("Updated")
        guard current.session(project)?.tabs?.first?.title == "Pi" else { throw Problem("Auto label became manual") }
        current = try raw()
        current.sessions![index].tabs![0].liveAgents = nil
        rex.reconcileTitles(&current,projects:[project],defaults:defaults)
        try checkLabel("Terminal")
        current = try raw()
        try rex.run(["window","rename","-s",id,"--",window,"Manual"])
        rex.reconcileTitles(&current,projects:[project],defaults:defaults)
        try checkLabel("Manual")
        current = try raw()
        rex.reconcileTitles(&current,projects:[project],defaults:defaults)
        try checkLabel("Manual")
        print("PASS shared Rex window titles follow the task, reset on exit and preserve manual edits")
    }
}
