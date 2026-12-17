import Foundation

@main struct Checks {
    static func main() throws {
        let pipe = Pipe()
        let screen = Data(String(repeating:"中文",count:32768).utf8)
        let live = Data("live".utf8)
        DispatchQueue.global().async {
            let writer = pipe.fileHandleForWriting
            writer.write(Data([0,3]))
            writer.write(Data([0,0]))
            writer.write(screen)
            writer.write(live)
            writer.closeFile()
        }
        let replay = try TerminalReplay.read(from:pipe.fileHandleForReading)
        precondition(replay == screen && pipe.fileHandleForReading.readDataToEndOfFile() == live)
        for bad in [[0,1], [0,0,0,2,42], [255,255,255,255]] {
            let broken = Pipe()
            broken.fileHandleForWriting.write(Data(bad.map { UInt8($0) }))
            broken.fileHandleForWriting.closeFile()
            let result = try TerminalReplay.read(from:broken.fileHandleForReading)
            precondition(result == nil)
        }
        print("PASS fragmented 192 KiB terminal replay, live boundary and truncated frames")
        do {
            var images = TerminalImages()
            let transfer = "\u{1b}7\u{1b}[11;3H\u{1b}_Ga=T,t=d,f=100,c=30,r=8,q=2,i=49408,m=1,C=1;iVBORw0K\u{1b}\\"
                         + "\u{1b}_Gm=0,q=2;Ggo=\u{1b}\\\u{1b}8"
            for byte in transfer.utf8 { _ = images.consume(Data([byte])) }
            precondition(images.images.count == 1)
            let first = images.images[0]
            precondition(first.cells == CGRect(x:2,y:10,width:30,height:8))
            let prefix = String(repeating:"\n",count:19)
            let source = NSHomeDirectory()+"/Pictures/My Screen.png"
            precondition(first.originalPath(in:prefix+source) == source)
            for unsafe in ["/etc/sample.png",source+"/../other.png","https://example.org/x.png","title\n"+source] {
                precondition(first.originalPath(in:prefix+unsafe) == nil)
            }
            func feed(_ text:String) { _ = images.consume(Data(text.utf8)) }
            feed(transfer.replacingOccurrences(of:"11;",with:"22;").replacingOccurrences(of:"49408",with:"49409"))
            precondition(images.images.count == 2)
            feed("\u{1b}_Ga=d,d=I,i=49408,q=2;\u{1b}\\")
            precondition(images.images.map(\.id) == [49409])
            feed("\u{1b}[2J")
            feed(transfer.replacingOccurrences(of:"t=d",with:"t=f"))
            feed(transfer.replacingOccurrences(of:"iVBORw0K",with:"abcdefgh"))
            precondition(images.images.isEmpty)
            print("PASS fragmented inline images, positions, local captions, delete, clear and invalid payloads")
        }
        do {
            func links(_ line:String,_ row:Int = 0,_ columns:Int = 160,local:Bool = true) -> [TerminalLink] {
                TerminalLink.links(in:line,row:row,columns:columns,local:local,directory:"/Users/test")
            }
            let path = "/private/tmp/claude-501/s/123/scratchpad/con/s1.png"
            let first = links("- 规则页： "+path)
            precondition(first.count == 1 && first[0].url.path == path && first[0].columns.lowerBound == 11)
            let wrapped = String(path.prefix(24))+"\n"+String(path.dropFirst(24))
            let hit = links(wrapped,1,24).first!
            precondition(hit.url.path == path)
            let segments = hit.segments(row:1,columns:24,rows:3)
            precondition(segments.map { $0.row } == [0,1,2])
            precondition(segments.map { $0.columns } == [0..<24,0..<24,0..<(path.count-48)])
            precondition(links(wrapped,0,24).first?.segments(row:0,columns:24,rows:3).map { $0.columns } == segments.map { $0.columns })
            let quoted = links("报告： '/Users/test/hello World/file.pdf'。").first!
            precondition(quoted.columns == 8..<40)
            let query = links("URL https://example.org/test?a=1&b=2。").first!
            precondition(query.columns == 4..<36)
            precondition(links(path,local:false).isEmpty)
            precondition(links("https://example.org/a?q=1。",local:false).first?.url.absoluteString == "https://example.org/a?q=1")
            precondition(links("file://remote/dir/no.txt").isEmpty && links("ssh://host/dir/a.png").isEmpty)
            precondition(links("README.md ./docs/intro.md:12:7").map{ $0.url.path } == ["/Users/test/README.md","/Users/test/docs/intro.md"])
            precondition(links("'/Users/test/demo file.pdf'").first?.url.path == "/Users/test/demo file.pdf")
            precondition(links("localhost:8080/path www.example.org").map{ $0.url.scheme } == ["http","https"])
            precondition(links("2. 找一个会调 /execute/simple 的功能，用普通账号走一遍").isEmpty)
            precondition(links("`/api/v1/jobs/123` '/execute/simple'").isEmpty)
            precondition(links("/execute/\nsimple",1,9).isEmpty)
            precondition(links("/execute/simple /usr/bin/env /Users/test/report.pdf").map { $0.url.path } ==
                         ["/usr/bin/env","/Users/test/report.pdf"])
            precondition(links("https://example.org/execute/simple localhost:8080/execute/simple").map { $0.url.scheme } ==
                         ["https","http"])
            precondition(links("file:///execute/simple").first?.url.isFileURL == true)
            print("PASS terminal link columns, wrapping, local paths, web URLs and remote isolation")
        }
        do {
            let root = Project(path:"/demo",name:"atlas")
            var tab = Tab(id:"tab",title:"Terminal",state:"blocked",stamp:"3",block:"shell",
                          tiles:["shell","a","b"].map { Tile(id:$0,rect:[]) },agent:"Claude",task:"Other pane",
                          liveAgents:["a":"Claude","b":"Codex"],
                          reports:["a":.init(state:"blocked",stamp:"3",task:"Review"),
                                   "b":.init(state:"done",stamp:"2",task:"Ship")])
            func list(_ read:[String:String] = [:]) -> AgentList {
                let s = Session(id:"s",label:root.label(in:[root]),active:tab.id,tabs:[tab])
                return AgentList(entries:AgentEntry.entries(host:"studio",projects:[root],snapshot:Snapshot(sessions:[s]),read:read))
            }
            let all = list()
            precondition(all.entries.count == 2 && all.badge?.group == .blocked && all.badge?.count == 1)
            let matches = all.matching("studio ATLAS codex ship")
            precondition(matches.count == 1 && matches[0].block == "b" && matches[0].group == .unread)
            precondition(list(["b":"2"]).matching("Ship").first?.group == .done)
            precondition(list(["b":"1"]).matching("Ship").first?.group == .unread)
            let local = AgentEntry.entries(host:"",projects:[root],snapshot:Snapshot(sessions:[all.entries[0].session]),read:[:])
            let history = (0..<3).map { i in
                SavedSession(id:UUID(),agent:"Codex",path:root.path,title:i == 2 ? "Notes" : "Ship",
                             updated:Date(timeIntervalSince1970:Double(3-i)))
            }
            let rows = AgentHistory.rows(history,projects:[root],live:local,query:"ATLAS codex")
            precondition(rows.map(\.id) == [history[1].id,history[2].id])
            precondition(AgentHistory.rows(history,projects:[root],live:all.entries,query:"Ship").count == 2)
            precondition(AgentHistory.rows(history,projects:[],live:[],query:"").isEmpty)
            precondition(AgentHistory.rows(history,projects:[root],live:[],query:history[1].id.uuidString).first?.id == history[1].id)
            print("PASS local Agent history search, live deduplication and original resume IDs")
            tab.liveAgents = nil
            precondition(list().entries.isEmpty)
            print("PASS agent grouping, pane identity, unread status, badge priority, remote search and shell exclusion")
        }
        var project = Project(path:"/example",name:"Example",color:"#808080")
        var branch = Project(path:"/feature",name:"Feature",parent:project.path)
        let accent = project.displayRGB(in:[project,branch])
        precondition(accent != 0x808080 && project.color == "#808080")
        precondition(branch.displayRGB(in:[project,branch]) == accent)
        project.name = "Renamed"
        project.color = nil
        precondition(project.displayRGB(in:[branch,project]) == accent)
        project.color = "#3e63dd"
        branch.color = "#808080"
        precondition(branch.displayRGB(in:[project]) == 0x3e63dd)
        branch.color = "9BCD1E"
        precondition(branch.displayRGB(in:[project]) == 0x9bcd1e)
        print("PASS stable project colors, inherited worktree accents and custom overrides")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        do {
            let bundle = dir.appendingPathComponent("Rex Projects.app")
            let executable = bundle.appendingPathComponent("Contents/MacOS/RexProjects")
            try FileManager.default.createDirectory(at:executable.deletingLastPathComponent(),withIntermediateDirectories:true)
            try FileManager.default.createSymbolicLink(at:executable,withDestinationURL:URL(fileURLWithPath:"/usr/bin/true"))
            precondition(!LoginItem.isEnabled(home:dir,bundle:bundle))
            try LoginItem.setEnabled(true,home:dir,bundle:bundle)
            precondition(LoginItem.isEnabled(home:dir,bundle:bundle))
            precondition(LoginItem.arguments(bundle) == ["/usr/bin/open","-g",bundle.path,"--args","--menu-only"])
            try LoginItem.setEnabled(false,home:dir,bundle:bundle)
            precondition(!LoginItem.isEnabled(home:dir,bundle:bundle))
            print("PASS one login switch, silent startup and spaces in bundle paths")
        }
        do {
            let fixtures = [(".pi/agent/sessions/sample", """
                {"type":"session","id":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa","cwd":"/example"}
                {"type":"message","message":{"role":"user","content":[{"type":"text","text":"First question\\nDetails"}]}}
                """),(".claude/projects/sample", """
                {"type":"user","sessionId":"bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb","cwd":"/feature","message":{"role":"user","content":"Question"}}
                {"type":"ai-title","aiTitle":"Generated"}
                {"type":"custom-title","customTitle":"Manual"}
                {"type":
                """)]
            for (folder,body) in fixtures {
                let path = dir.appendingPathComponent(folder)
                try FileManager.default.createDirectory(at:path,withIntermediateDirectories:true)
                try body.write(to:path.appendingPathComponent("qa.jsonl"),atomically:true,encoding:.utf8)
            }
            let db = dir.appendingPathComponent(".codex/state_5.sqlite")
            try FileManager.default.createDirectory(at:db.deletingLastPathComponent(),withIntermediateDirectories:true)
            _ = try Command.run("/usr/bin/sqlite3",[db.path,"""
                CREATE TABLE threads(id,cwd,title,name,updated_at,archived,source);
                INSERT INTO threads VALUES ('cccccccc-cccc-cccc-cccc-cccccccccccc','/example','Question','Task',5,0,'cli'),
                  ('dddddddd-dddd-dddd-dddd-dddddddddddd','/example','Hidden','',6,1,'cli'),
                  ('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee','/example','Tool','',7,0,'exec');
                """])
            let history = SavedSession.read(paths:["/example"],home:dir)
            precondition(history.map(\.title) == ["First question","Task"])
            precondition(history.map(\.launch) == [.pi,.codexResume])
            let branchHistory = SavedSession.read(paths:["/feature"],home:dir)
            precondition(branchHistory.map(\.title) == ["Manual"] && branchHistory[0].launch == .resume)
            for (item,flag) in [(history[0],"--session"),(history[1],"resume"),(branchHistory[0],"--resume")] {
                let args = item.launch.arguments(local:true,resumeID:item.id)
                precondition(args.count == 8 && args[5].hasSuffix("/" + item.launch.routeTool))
                precondition(args[6] == flag && args[7] == item.id.uuidString.lowercased())
            }
            let active = Tab(id:"1",title:"Codex",state:"idle",stamp:"",block:nil,tiles:nil,agent:"Codex",task:nil,terminalTitle:"Build QA | sample")
            precondition(active.topic == "Build QA")
            var mixed = Tab(id:"2",title:"Codex",state:"working",stamp:"",block:"a",tiles:nil,agent:"Codex",task:nil,
                            liveAgents:["a":"Claude","b":"Pi","c":"Codex"])
            precondition(mixed.foregroundAgent() == "Claude")
            precondition(mixed.foregroundAgent(in:"b") == "Pi" && mixed.foregroundAgent(in:"c") == "Codex")
            precondition(mixed.foregroundAgent(in:"shell") == nil)
            precondition(!mixed.agentWorking())
            mixed.reports = ["a":.init(state:"working",stamp:"1",task:nil),
                             "c":.init(state:"working",stamp:"1",task:nil)]
            precondition(mixed.agentWorking() && mixed.agentWorking(in:"c") && !mixed.agentWorking(in:"b"))
            mixed.reports?["a"] = .init(state:"done",stamp:"2",task:nil)
            precondition(!mixed.agentWorking())
            precondition(AgentList.withoutSpinner("⠧ Build QA") == "Build QA")
            precondition(AgentList.withoutSpinner("Build ⠧ QA") == "Build ⠧ QA")
            var attention = AgentAttention()
            func sample(_ state:String,_ active:Bool = false,server:String = "1",partial:Bool = false)
                -> (send:[String:AgentEntry],remove:Set<String>) {
                mixed.reports?["c"] = .init(state:state,stamp:UUID().uuidString,task:"private text")
                let session = Session(id:"s",label:"demo",active:"2",tabs:[mixed])
                let snapshot = Snapshot(instance:server,sessions:[session],incomplete:partial)
                return attention.update(host:"",snapshot:snapshot,active:active)
            }
            precondition(sample("blocked").send.isEmpty)
            for state in ["working","done","idle","error","unknown"] { precondition(sample(state).send.isEmpty) }
            precondition(sample("blocked",true).send.isEmpty && sample("blocked").send.isEmpty)
            precondition(sample("working").send.isEmpty)
            let prompts = sample("blocked").send
            precondition(prompts.count == 1 && prompts.values.first?.block == "c")
            precondition(!prompts.keys.first!.contains("private text") && sample("blocked").send.isEmpty)
            mixed.reports?["a"] = .init(state:"blocked",stamp:"3",task:nil)
            let second = sample("blocked").send
            precondition(second.count == 1 && second.values.first?.block == "a")
            precondition(sample("working").remove == Set(prompts.keys))
            precondition(sample("blocked").send.keys.first == prompts.keys.first)
            precondition(sample("blocked",server:"2").send.isEmpty)
            precondition(sample("working",partial:true).send.isEmpty && sample("blocked").send.isEmpty)
            _ = attention.update(host:"",snapshot:nil,active:false)
            precondition(sample("blocked").send.isEmpty)
            mixed.liveAgents = nil
            precondition(sample("blocked").remove.count == 2)
            print("PASS background input alerts, foreground suppression, split deduplication and reconnect")
            precondition(mixed.foregroundAgent() == nil)
            print("PASS project tree follows focused agent, shell and process exit")
            print("PASS project-specific Claude, Pi and Codex titles, archive filtering and partial transcripts")
        }
        do {
            let url = dir.appendingPathComponent("preview.md")
            let source = """
            # Preview

            - [Guide](guide.md)

            | File | Value |
            | --- | --- |
            | md | one |

            ```swift
            print(1)
            ```
            """
            try source.write(to:url,atomically:true,encoding:.utf8)
            let doc = try MarkdownDocument(url:url)
            precondition(doc.source == source && doc.blocks.count == 4)
            precondition(doc.blocks[1].marker != nil && doc.blocks[2].table.count == 2)
            precondition(doc.blocks[1].text.runs.first?.link?.lastPathComponent == "guide.md")
            precondition(String(doc.blocks[3].text.characters).contains("print(1)"))
            print("PASS Markdown headings, lists, links, tables, code and source")
        }
        let root = dir.appendingPathComponent("带 空格 $x")
        let tree = dir.appendingPathComponent("tree")
        func git(_ args: String...) throws {
            _ = try Command.run("/usr/bin/git", ["-C",root.path,"-c","core.hooksPath=/dev/null","-c","commit.gpgsign=false"] + args)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try git("init","-q")
        try git("-c","user.name=Test","-c","user.email=t@example.org","commit","--allow-empty","-m","init")
        try Catalog.createTree(from:Project(path:root.path,name:"Repo"),branch:"feat/foo",in:tree)
        var list = Catalog()
        list.add(root)
        list.add(root)
        list.scan()
        precondition(list.projects.count == 2 && list.projects[1].parent == root.path && list.projects[1].name == "feat/foo")
        list.remove(list.projects[1])
        list.scan()
        precondition(list.projects.count == 1)
        list.hidden.removeAll()
        list.scan()
        try git("worktree","remove",tree.path)
        list.scan()
        precondition(list.projects.count == 1)
        var catalog = Catalog(projects:[
            Project(path:"/src",name:"Repo",color:"#808080"),
            Project(path:"/a",name:"release",parent:"/src"),
            Project(path:"/b",name:"release",parent:"/src")
        ])
        let a = catalog.projects
        precondition(a.count == 3 && a[1].parent == "/src" && a[1].label(in:a) != a[2].label(in:a))
        let out = dir.appendingPathComponent("catalog.json")
        try Catalog().save(to:out)
        let empty = try Catalog.load(out)
        precondition(empty.projects.isEmpty && empty.hidden.isEmpty)
        do {
            var local = empty
            local.pinHome()
            local.add(Catalog.home)
            let home = local.projects[0]
            precondition(local.projects.count == 1 && home.isHome && home.name == "Home")
            let other = Project(path:"/demo/Home",name:"Home")
            let repo = Project(path:"/demo/repo",name:"Repo")
            let imported = Project(path:Catalog.home.path,name:"Home",color:"#127654")
            var migrated = Catalog(projects:[other,repo,imported],hidden:[Catalog.home.path])
            migrated.pinHome()
            migrated.pinHome()
            migrated.move(repo.path,-1)
            migrated.move(repo.path,-1)
            migrated.move(imported.path,1)
            migrated.remove(imported)
            precondition(migrated.projects == [imported,repo,other] && migrated.hidden.isEmpty)
            precondition(imported.usesHomeIcon(local:true) && !other.usesHomeIcon(local:true))
            precondition(imported.suffix == home.suffix)
            print("PASS local Home defaults, migration, fixed position and same-name folders")
        }
        try catalog.save(to:out)
        let copy = try Catalog.load(out)
        precondition(copy == catalog)
        catalog.move("/b",-1)
        precondition(catalog.projects[1].path == "/b")
        catalog.remove(a[0])
        precondition(catalog.projects.isEmpty)
        precondition(Launch.claude.arguments(local:true).last!.contains("/claude-auto") && Launch.codex.arguments(local:true).last!.contains("/codex-auto"))
        precondition(Set(Launch.allCases.map(\.shortcut)).count == Launch.allCases.count)
        precondition(Launch.claude.options.isEmpty && Launch.claudeLast.options == ["--continue"] && Launch.claudeLast.short == "cl")
        precondition(Launch.resume.options == ["--resume"])
        for action in [Launch.codex,.codexResume,.codexLast] {
            let args = action.arguments(local:true)
            precondition(args[5].hasSuffix("/codex-auto"))
            precondition(!args.joined().contains("bypass"))
            precondition(action.arguments(local:false).suffix(action.options.count) == action.options[...])
        }
        precondition(Launch.codexResume.options == ["resume"] && Launch.codexLast.options == ["resume","--last"])
        let stub = dir.appendingPathComponent("rex")
        let calls = dir.appendingPathComponent("calls")
        try """
        #!/bin/sh
        echo "$*" >> "$(dirname "$0")/calls"
        """.write(to:stub,atomically:true,encoding:.utf8)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:stub.path)
        try Rex("studio",executable:stub.path).focus(.init(session:"sid",window:"wid"))
        let lines = try String(contentsOf:calls,encoding:.utf8).split(separator:"\n")
        precondition(lines.count == 1 && lines[0].hasSuffix("-S studio window focus -s sid wid"))
        print("PASS catalog, worktrees, tab selection, launch commands")
        if let socket = ProcessInfo.processInfo.environment["REX_TEST_SOCKET"] {
            precondition(socket.hasPrefix("/tmp/rexp.") && socket.hasSuffix("/test.sock"))
            let rex = Rex(socket,executable:ProcessInfo.processInfo.environment["REX_TEST_BINARY"]!)
            // Exercise the local PID inspection path without touching the user's server.
            let wrapper = dir.appendingPathComponent("test-local-rex")
            let cli = rex.executable.replacingOccurrences(of:"'",with:"'\\''")
            try "#!/bin/sh\nexec '\(cli)' --autostart=false -S '\(socket)' \"$@\"\n"
                .write(to:wrapper,atomically:true,encoding:.utf8)
            try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:wrapper.path)
            let local = Rex(executable:wrapper.path)
            try FileManager.default.copyItem(atPath:"/bin/sleep",toPath:dir.appendingPathComponent("claude").path)
            for (command,expected) in [("read -r answer",""),("/bin/bash -c 'sleep 30; :'","bash"),("./claude 30","Claude")] {
                let script = #"printf "\033]7501;state=idle:app=codex\007"; "# + command + "; :"
                let raw = try local.run(["new","LocalCloseQA","--json","-c",dir.path,"--shell=none","--","/bin/zsh","-fc",script])
                let session = try JSONDecoder().decode(Created.self,from:raw).session_id
                defer { _ = try? local.run(["kill",session]) }
                Thread.sleep(forTimeInterval:0.35)
                let (_,tab,_) = try local.snapshot().terminal(.init(session:session))
                precondition(tab.agent == "Codex" && tab.state == "idle" && !tab.stamp.isEmpty)
                let jobs = try local.close(session:session,tab:tab.id)
                guard jobs == (expected.isEmpty ? [] : ["Codex · " + expected]) else {
                    throw Problem("Expected \(expected) with an idle parent, got \(jobs)")
                }
            }
            print("PASS local idle agent closes, nested shell and child agent require confirmation")
            let initial = try rex.network()
            precondition(initial.state == "disabled" && initial.login == nil && initial.pairingAddress == nil)
            let stopped = try rex.network(["off"])
            precondition(stopped.state == "disabled")
            precondition(NetworkNode.validName("mac-pro") && !NetworkNode.validName("-x"))
            precondition(NetworkNode.validEndpoint("https://mac-pro.test.ts.net") && !NetworkNode.validEndpoint("http://example.org"))
            precondition(!NetworkNode.validEndpoint("https://user:password@host"))
            let login = try JSONDecoder().decode(NetworkNode.self,from:Data(#"{"state":"needs_login","auth_url":"https://login.tailscale.com/a/example"}"#.utf8))
            precondition(login.login?.host == "login.tailscale.com" && login.pairingAddress == nil)
            let ready = try JSONDecoder().decode(NetworkNode.self,from:Data(#"{"state":"running","https":{"state":"available","url":"https://node.example.ts.net"}}"#.utf8))
            precondition(ready.pairingAddress == "https://node.example.ts.net" && ready.login == nil)
            let certOff = try JSONDecoder().decode(NetworkNode.self,from:Data(#"{"state":"disabled","error":"HTTPS certificates are off for this tailnet. Turn them on ..."}"#.utf8))
            let pending = try JSONDecoder().decode(NetworkNode.self,from:Data(#"{"state":"running","https":{"state":"pending"}}"#.utf8))
            let failure = try JSONDecoder().decode(NetworkNode.self,from:Data(#"{"state":"running","error":"connection failed"}"#.utf8))
            precondition(certOff.needsHTTPSCertificates && !certOff.awaitingHTTPS)
            precondition(pending.awaitingHTTPS && pending.pairingAddress == nil)
            precondition(!failure.needsHTTPSCertificates && !failure.awaitingHTTPS)
            precondition(!initial.awaitingHTTPS && !login.awaitingHTTPS && !ready.awaitingHTTPS)
            print("PASS Tailscale disabled, off, simulated login, certificate error, pending and paired states")
            let tools = dir.appendingPathComponent("Route")
            try FileManager.default.createDirectory(at:tools,withIntermediateDirectories:false)
            for name in ["claude-auto","codex-auto","pi-auto"] {
                let wrapper = tools.appendingPathComponent(name)
                try """
                #!/bin/sh
                printf '%s|%s|%s\\n' "${0##*/}" "$*" "$PWD" >> "$PWD/log"
                """.write(to:wrapper,atomically:true,encoding:.utf8)
                try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:wrapper.path)
            }
            struct Created:Decodable { let session_id:String }
            // Use the actual shortcuts in an isolated zsh startup directory.
            let shell = dir.appendingPathComponent("Shell")
            try FileManager.default.createDirectory(at:shell,withIntermediateDirectories:false)
            try FileManager.default.copyItem(at:URL(fileURLWithPath:"Shell/.zshenv"),to:shell.appendingPathComponent(".zshenv"))
            // A dedicated agent tab must survive an interrupt in the agent.
            do {
                var args = Launch.claude.arguments(local:true)
                args[5] = "/bin/sleep"
                args.append("30")
                let raw = try rex.run(["new","InterruptQA","--json","-c",tools.path,"--env","ZDOTDIR="+tools.path] + args)
                let id = try JSONDecoder().decode(Created.self,from:raw).session_id
                defer { _ = try? rex.run(["kill",id]) }
                let (_,tab,block) = try rex.snapshot().terminal(.init(session:id))
                Thread.sleep(forTimeInterval:0.35)
                try rex.run(["block","send","-s",id,"-b",block,"\u{3}"])
                Thread.sleep(forTimeInterval:0.45)
                let (_,after,same) = try rex.snapshot().terminal(.init(session:id,window:tab.id))
                precondition(after.id == tab.id && same == block)
                try rex.run(["block","send","-s",id,"-b",block,"printf resumed > ctrl-c-ok\r"])
                let proof = tools.appendingPathComponent("ctrl-c-ok")
                for _ in 0..<50 {
                    if FileManager.default.fileExists(atPath:proof.path) { break }
                    Thread.sleep(forTimeInterval:0.05)
                }
                let value = try String(contentsOf:proof,encoding:.utf8)
                precondition(value == "resumed")
                print("PASS Ctrl+C in dedicated tab returns to an interactive shell in the same pane and directory")
            }
            let data = try rex.run(["new","InPlaceQA","--json","-c",tools.path,"--env","ZDOTDIR="+shell.path,"--env","REX_PROJECTS_ZDOTDIR="+tools.path,"--env","PS1=❯ ","--shell=none","--","/bin/zsh","-i"])
            let sid = try JSONDecoder().decode(Created.self,from:data).session_id
            defer { _ = try? rex.run(["kill",sid]) }
            let target = Rex.Destination(session:sid)
            let (_,window,pane) = try rex.snapshot().terminal(target)
            try rex.run(["window","rename","-s",sid,"--",window.id,"Agent QA"])
            let renamed = try rex.snapshot().terminal(target)
            precondition(renamed.1.title == "Agent QA")
            try rex.run(["split","-s",sid,"-b",pane,"--json","--shell=none","--","/bin/sleep","60"])
            let (_,_,busyPane) = try rex.snapshot().terminal(target)
            precondition(pane != busyPane)
            Thread.sleep(forTimeInterval:0.35)
            func launch(_ action:Launch,_ block:String) throws -> Rex.LaunchPlacement {
                try rex.launchHere(action,session:sid,tab:window.id,block:block)
            }
            let occupied = try launch(.codex,busyPane)
            precondition(occupied == .newTab)
            do {
                _ = try launch(.codex,"missing")
                preconditionFailure("A missing pane must not trigger another launch")
            } catch is Problem {}
            let record = tools.appendingPathComponent("log")
            var expected = ""
            for action in [Launch.claude,.codex,.claudeLast,.resume,.codexResume,.codexLast,.pi] {
                let placement = try launch(action,pane)
                precondition(placement == .currentPane)
                expected += action.routeTool + "|" + action.options.joined(separator:" ") + "|" + tools.path + "\n"
                for _ in 0..<40 {
                    if (try? String(contentsOf:record,encoding:.utf8)) == expected { break }
                    Thread.sleep(forTimeInterval:0.05)
                }
                let actual = try String(contentsOf:record,encoding:.utf8)
                precondition(actual == expected)
                Thread.sleep(forTimeInterval:0.1)
            }
            try rex.run(["block","send","-s",sid,"-b",pane,"draft"])
            Thread.sleep(forTimeInterval:0.15)
            let drafting = try launch(.claude,pane)
            precondition(drafting == .newTab)
            let draft = try rex.run(["block","call","-s",sid,"-b",pane,"format"])
            precondition(String(decoding:draft,as:UTF8.self).contains("draft"))
            let after = try rex.snapshot()
            precondition(after.sessions?.first(where:{$0.id==sid})?.tabs?.count == 1)
            print("PASS seven current-pane launches, arguments, working directory, new-tab fallback for busy panes and drafts, missing pane protection")
            let p = list.projects[0]
            let dest = try rex.resolve(p, in:list, launch:nil)
            defer { _ = try? rex.run(["kill",dest.session]) }
            let again = try rex.resolve(p, in:list, launch:nil)
            precondition(dest.session == again.session)
            let tab = try rex.resolve(p, in:list, launch:.terminal)
            let snap = try rex.snapshot()
            precondition(snap.session(p)?.tabs?.count == 2 && snap.session(p)?.tabs?.last?.id == tab.window)
            precondition(snap.endpoint == socket)
            let (_,selected,block) = try snap.terminal(tab)
            precondition(selected.id == tab.window && !block.isEmpty)
            precondition((try? snap.terminal(.init(session:dest.session,window:"missing"))) == nil)
            try rex.focus(tab)
            let focused = try rex.snapshot().terminal(dest)
            precondition(focused.2 == block)
            for direction in ["right","below"] {
                try rex.run(["split","-s",dest.session,"--split",direction,"-c",p.path,"--json"])
            }
            let (_,split,selectedBlock) = try rex.snapshot().terminal(tab)
            let tiles = split.tiles ?? []
            precondition(tiles.count == 3 && tiles.last?.id == selectedBlock)
            precondition(tiles.last?.rect == [0.5,0.5,0.5,0.5])
            try rex.run(["block","close","-s",dest.session,"-w",split.id,selectedBlock])
            let two = try rex.snapshot().terminal(tab)
            precondition(two.1.tiles?.count == 2)
            print("PASS split right, below, focus and close pane")
            let closing = CloseTarget(host:"",tab:two.1.id,block:nil)
            let partial = CloseTarget(host:"",tab:two.1.id,block:two.2)
            for pane in two.1.tiles ?? [] {
                precondition(closing.includes(host:"",tab:two.1.id,block:pane.id))
                precondition(!closing.includes(host:"remote",tab:two.1.id,block:pane.id))
                precondition(!closing.includes(host:"",tab:"other",block:pane.id))
                precondition(partial.includes(host:"",tab:two.1.id,block:pane.id) == (pane.id == two.2))
            }
            var preview = snap
            preview.removeTab(two.1.id,session:dest.session)
            precondition(preview.session(p)?.tabs?.count == 1)
            print("PASS close suppresses only the intended disconnect, preserves adjacent tab")
            let info = try rex.run(["window","ls","-s",dest.session,"--json"])
            let text = String(decoding: info,as:UTF8.self)
            precondition(text.contains("Terminal"))
            // Closing the last window leaves a named session in Rex.
            for current in snap.session(p)?.tabs ?? [] {
                _ = try rex.close(session:dest.session,tab:current.id,confirmed:true)
            }
            let empty = try rex.snapshot()
            precondition(empty.session(p) == nil)
            let reopened = try rex.resolve(p,in:list,launch:nil)
            precondition(reopened.session == dest.session)
            let restored = try rex.snapshot()
            let (_,fresh,_) = try restored.terminal(reopened)
            precondition(restored.session(p)?.tabs?.count == 1 && fresh.title == "Terminal")
            let reused = try rex.resolve(p,in:list,launch:nil)
            let afterReuse = try rex.snapshot()
            let (_,same,_) = try afterReuse.terminal(reused)
            precondition(same.id == fresh.id && afterReuse.session(p)?.tabs?.count == 1)
            print("PASS reopen an empty project session and reuse the replacement terminal")
            print("PASS real Rex create, reuse, second tab, snapshot, cleanup")
        }
    }
}
