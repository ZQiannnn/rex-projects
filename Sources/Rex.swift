import Foundation
import Darwin

enum Launch: String, CaseIterable {
    case claude = "Claude", claudeLast = "Claude Last", resume = "Claude Resume", codex = "Codex", codexResume = "Codex Resume", codexLast = "Codex Last", pi = "Pi", terminal = "Terminal"
    var short: String {
        switch self {
        case .claude: return "cc"
        case .codex: return "cx"
        case .claudeLast: return "cl"
        case .resume: return "cr"
        case .codexResume: return "xr"
        case .codexLast: return "xl"
        case .pi: return "pi"
        case .terminal: return "zsh"
        }
    }
    var title: String {
        switch self {
        case .claude: return L("启动 Claude  ·  cc")
        case .codex: return L("启动 Codex  ·  cx")
        case .claudeLast: return L("继续最近的 Claude 会话  ·  cl")
        case .resume: return L("选择 Claude 历史会话  ·  cr")
        case .codexResume: return L("选择 Codex 历史会话  ·  xr")
        case .codexLast: return L("继续最近的 Codex 会话  ·  xl")
        case .pi: return L("启动本地 Pi  ·  pi")
        case .terminal: return L("新建终端")
        }
    }
    var key: String {
        switch self {
        case .claude: return "c"
        case .codex: return "x"
        case .claudeLast: return "l"
        case .resume: return "r"
        case .codexResume: return "x"
        case .codexLast: return "l"
        case .pi: return "p"
        case .terminal: return "t"
        }
    }
    var shiftedShortcut: Bool { self == .codexResume || self == .claudeLast }
    var shortcut: String {
        (self == .terminal ? "⌘" : shiftedShortcut ? "⌥⇧⌘" : "⌥⌘") + key.uppercased()
    }
    var options: [String] {
        var args: [String] = []
        if self == .claudeLast { args.append("--continue") }
        if self == .resume { args.append("--resume") }
        if self == .codexResume { args = ["resume"] }
        if self == .codexLast { args = ["resume","--last"] }
        return args
    }
    var routeTool:String {
        if self == .pi { return "pi-auto" }
        return [Launch.codex,.codexResume,.codexLast].contains(self) ? "codex-auto" : "claude-auto"
    }
    func arguments(local: Bool, resumeID:UUID? = nil) -> [String] {
        if self == .terminal {
            if local {
                let dir = Bundle.main.resourceURL!.appendingPathComponent("Shell").path
                guard FileManager.default.fileExists(atPath:dir + "/.zshenv") else { return [] }
                var args = ["--env","ZDOTDIR=" + dir]
                if let old = ProcessInfo.processInfo.environment["ZDOTDIR"], old != dir {
                    args += ["--env","REX_PROJECTS_ZDOTDIR=" + old]
                }
                return args + ["--shell=none","--","/bin/zsh","-il"]
            }
            let script = #"for base in "$HOME/Applications" /Applications; do dir="$base/Rex Projects.app/Contents/Resources/Shell"; if [ -r "$dir/.zshenv" ]; then export REX_PROJECTS_ZDOTDIR="$ZDOTDIR" ZDOTDIR="$dir"; break; fi; done; exec /bin/zsh -il"#
            return ["--shell=none","--","/bin/sh","-c",script]
        }
        // Keep the terminal alive when its initial agent exits, including SIGINT.
        // A caught (not ignored) INT is reset to default for the child command.
        let script = #"""
        trap ':' INT
        tool=$1
        shift
        if [ "${tool#/}" = "$tool" ]; then
          app="$HOME/Applications/Rex Projects.app/Contents/Resources/Route/$tool"
          if [ ! -x "$app" ]; then app="/Applications/Rex Projects.app/Contents/Resources/Route/$tool"; fi
          if [ ! -x "$app" ]; then app="$HOME/.local/bin/$tool"; fi
        else
          app=$tool
        fi
        "$app" "$@"
        trap - INT
        dir="${app%/*}/../Shell"
        if [ -r "$dir/.zshenv" ]; then
          export REX_PROJECTS_ZDOTDIR="$ZDOTDIR" ZDOTDIR="$dir"
        fi
        exec /bin/zsh -il
        """#
        let tool = local ? Bundle.main.resourceURL!.appendingPathComponent("Route/" + routeTool).path : routeTool
        var args = ["--","/bin/sh","-c",script,"rex-projects",tool] + options
        if local, let resumeID {
            if self == .pi { args.append("--session") }
            args.append(resumeID.uuidString.lowercased())
        }
        return args
    }
}

struct Tile: Decodable, Identifiable, Equatable {
    let id: String
    let rect: [Double]
}

struct Tab: Identifiable, Decodable, Equatable {
    let id: String
    let title: String
    let state: String
    let stamp: String
    let block: String?
    let tiles: [Tile]?
    let agent: String?
    var task: String?
    var terminalTitle: String?
    var liveAgents: [String:String]?
    struct Report: Decodable, Equatable {
        let state, stamp: String
        let task: String?
    }
    var reports: [String:Report]?

    // A tab title or status can outlive a process or belong to a different split.
    func foregroundAgent(in selectedBlock: String? = nil) -> String? {
        guard let id = selectedBlock ?? block else { return nil }
        return liveAgents?[id]
    }

    func agentWorking(in selectedBlock:String? = nil) -> Bool {
        guard let id = selectedBlock ?? block, let agent = liveAgents?[id] else { return false }
        return (agent == "Claude" || agent == "Codex") && reports?[id]?.state == "working"
    }

    var reportedTopic: String? {
        guard let agent else { return nil }
        for value in [task, terminalTitle] {
            guard var text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { continue }
            if let split = text.range(of:" | ",options:.backwards) { text = String(text[..<split.lowerBound]) }
            if text.hasPrefix("π - ") || ["terminal", "claude code", "openai codex", "codex resume",
                "claude resume", "claude last", "claude fable", "codex last", agent.lowercased()].contains(text.lowercased()) { continue }
            if !text.isEmpty { return String(text.prefix(120)) }
        }
        return nil
    }
    var topic:String? {
        guard agent != nil else { return nil }
        return !title.isEmpty && !Launch.allCases.contains(where:{ $0.rawValue == title }) ? title : reportedTopic
    }
    var displayTitle: String { topic ?? title }
}
struct CloseTarget {
    let host, tab: String
    let block: String?
    func includes(host:String,tab:String,block:String) -> Bool {
        self.host == host && self.tab == tab && (self.block == nil || self.block == block)
    }
}

struct Session: Identifiable, Decodable, Equatable {
    let id, label: String
    let active: String?
    var tabs: [Tab]?
}
struct Snapshot: Decodable, Equatable {
    var instance: String?
    var network: String?
    var address: String?
    var sessions: [Session]?
    var endpoint: String?
    var incomplete: Bool?
    mutating func removeTab(_ id:String,session:String) {
        guard let i = sessions?.firstIndex(where: { $0.id == session }) else { return }
        sessions?[i].tabs?.removeAll { $0.id == id }
        if sessions?[i].tabs?.isEmpty == true { sessions?.remove(at:i) }
    }
    func session(_ p: Project) -> Session? { sessions?.first { $0.label.hasSuffix(p.suffix) } }
    func terminal(_ dest: Rex.Destination) throws -> (Session,Tab,String) {
        guard let s = sessions?.first(where: { $0.id == dest.session }),
              let tabs = s.tabs,
              let t = tabs.first(where: { $0.id == (dest.window ?? s.active) })
                ?? (dest.window == nil ? tabs.first : nil), let block = t.block else {
            throw Problem(L("找不到对应的终端，可能已被关闭。"))
        }
        return (s,t,block)
    }
}

struct Rex {
    static var available: Bool { FileManager.default.isExecutableFile(atPath:binary) }
    static var binary: String {
        let installed = Catalog.home.path + "/Library/Application Support/Rex Projects/Server/Rex Server.app/Contents/MacOS/rex"
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Rex Server.app/Contents/MacOS/rex").path
        let support = Catalog.home.path + "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
        let helper = "/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
        return [bundled, installed, support, Catalog.home.path + "/Applications" + helper, "/Applications" + helper,
                Catalog.home.path + "/Applications/Rex.app/Contents/Helpers/Rex Server.app/Contents/MacOS/rex",
                "/Applications/Rex.app/Contents/Helpers/Rex Server.app/Contents/MacOS/rex",
                Catalog.home.path + "/.local/bin/rex", "/usr/local/bin/rex", "/opt/homebrew/bin/rex"]
            .first { FileManager.default.isExecutableFile(atPath: $0) } ?? installed
    }
    let executable: String
    let host: String
    init(_ host: String = "", executable: String = Rex.binary) {
        self.host = host
        self.executable = executable
    }
    @discardableResult func run(_ args: [String]) throws -> Data {
        guard FileManager.default.isExecutableFile(atPath:executable) else {
            throw Problem(L("未找到终端服务。请在「设置 → 通用」中安装。"))
        }
        return try Command.run(executable, ["--timeout", "5s"] + (host.isEmpty ? [] : ["-S", host]) + args)
    }
    func hosts() throws -> [String] {
        struct Reply: Decodable {
            struct Entry: Decodable { let label: String }
            let hosts: [Entry]?
        }
        return try JSONDecoder().decode(Reply.self, from: run(["hosts", "--json"])).hosts?.map(\.label) ?? []
    }
    func catalog() throws -> Catalog {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        try run(["cp", ":" + Catalog.relative, temp.path])
        return try Catalog.load(temp)
    }

    // Match a live program report to the same foreground process. A launcher
    // can remain the process-group leader while Codex waits for a prompt.
    static let programIdentity = #"""
    local function agent(name)
      name=string.lower(name or "")
      if name:find("claude",1,true) then return "Claude" end
      if name=="pi" or name=="pi-auto" or name:match("/pi$") then return "Pi" end
      if name:find("codex",1,true) then return "Codex" end
    end
    local shells={zsh=true,bash=true,sh=true,fish=true,dash=true,ksh=true,tcsh=true,nu=true}
    local function atPrompt(proc)
      local fg,child=proc.foreground,proc.child
      return fg and child and shells[fg.name] and not fg.script and
        (fg.pid==child.pid or (child.name=="login" and #(proc.ancestors or {})==1))
    end
    local function foregroundAgent(proc,status)
      if not proc or proc.last_exit then return nil end
      local top=proc.foreground or proc.child
      if not top then return nil end
      local direct=agent(top.name)
      if direct then return direct end
      local best,stamp=nil,""
      for _,r in ipairs(status and status.records or {}) do
        if top.pid and r.owner and r.owner.pid==top.pid and (r.updated_at or "")>=stamp then
          local app=agent(r.effective_app) or agent(r.app)
          if app then best,stamp=app,r.updated_at or "" end
        end
      end
      return best
    end
    """#

    // One CLI connection per refresh. Only window labels and reported status leave Rex.
    static let query = programIdentity + "\n" + #"""
    local result = {}
    local server = rex.call("server.status")
    for _,listener in ipairs(server and server.listeners or {}) do
      if listener.transport=="unix" and listener.addresses and (listener.primary or not result.endpoint) then
        result.endpoint=listener.addresses[1]
      end
    end
    result.instance=server and server.instance_id
    local ts = server and server.tailscale
    if ts then
      result.network=ts.state
      if ts.https and ts.https.state=="available" then result.address=ts.https.url end
    end
    local function append(o,key,item)
      o[key] = o[key] or {}
      table.insert(o[key],item)
    end
    local rank = {idle=0,done=1,working=2,error=3,blocked=4}
    for _,s in ipairs(assert(rex.call("session.list")).sessions or {}) do
      local session = {id=s.session_id,label=s.label or ""}
      local attached = rex.call("session.attach",{session_id=s.session_id})
      if not attached then result.incomplete=true end
      session.active=attached and attached.view.active_window_id
      for _,w in ipairs(attached and attached.view.windows or {}) do
        local t = {id=w.window_id,title=w.label or "Terminal",state="idle",stamp=""}
          local terminal,live,foreground={},{},{}
        local function tile(node)
          if not node then return end
          if node.split then tile(node.split.before); tile(node.split.after)
          elseif node.rect and terminal[node.block_id] then
            append(t,"tiles",{id=node.block_id,rect=node.rect})
          end
        end
        for _,layer in ipairs(w.layers or {}) do
          for _,b in ipairs(layer.blocks or {}) do
            if b.creator_name=="com.superlogical.terminal" then
              terminal[b.block_id]=true
              if not t.block or w.focused_block_id==b.block_id then t.block=b.block_id end
              local proc=rex.call("com.superlogical.terminal.process",{session_id=s.session_id,block_id=b.block_id})
              local fg=proc and proc.foreground or {}
              foreground[b.block_id]=fg
              t.agent=t.agent or agent(fg.name) or agent(fg.path)
              local status=rex.call("com.superlogical.terminal.program_status",{session_id=s.session_id,block_id=b.block_id})
              live[b.block_id]=foregroundAgent(proc,status)
              local current=live[b.block_id]
              local report=nil
              for _,r in ipairs(status and status.records or {}) do
                local who=agent(r.effective_app) or agent(r.app) or agent((r.owner or {}).name)
                if who then t.agent=who end
                if current and who==current and (not r.owner or not r.owner.pid or r.owner.pid==fg.pid)
                   and (not report or (r.updated_at or "")>report.stamp) then
                  report={state=r.state or "idle",stamp=r.updated_at or "",task=r.title or r.msg}
                end
                if (rank[r.state] or 0)>rank[t.state] or (r.state==t.state and (r.updated_at or "")>t.stamp) then
                  t.state=r.state
                  t.task=r.title or r.msg
                  t.stamp=r.updated_at or ""
                end
              end
              if report then
                t.reports=t.reports or {}
                t.reports[b.block_id]=report
              end
            end
          end
          if layer.kind=="tiled" then tile(layer.layout) end
        end
        if t.block then
          if t.title=="Terminal" and live[t.block] then t.title=live[t.block] end
          if next(live) then t.liveAgents=live end
          t.agent=live[t.block] or t.agent or agent(t.title)
          if t.agent then
            local ref={session_id=s.session_id,block_id=t.block}
            local reported=rex.call("com.superlogical.terminal.title",ref)
            if reported and reported.title and #reported.title<=1024 then
              local fg=foreground[t.block]
              local folder=(fg.cwd or ""):match("([^/]+)/?$")
              if reported.owner and reported.owner.pid==fg.pid and reported.title~=folder then
                t.terminalTitle=reported.title
              end
            end
          end
          append(session,"tabs",t)
        end
      end
      if session.tabs then append(result,"sessions",session) end
    end
    return result
    """#
    func snapshot() throws -> Snapshot {
        try JSONDecoder().decode(Snapshot.self, from: run(["do","-e",Self.query,"--json"]))
    }

    struct Destination {
        var session: String
        var window: String?
    }
    func resolve(_ p: Project, in catalog: Catalog, launch: Launch?, resumeID:UUID? = nil) throws -> Destination {
        struct Created: Decodable { let session_id: String }
        struct Added: Decodable { let window_id: String }
        struct List: Decodable {
            struct Row: Decodable { let session_id: String; let label: String? }
            var sessions: [Row]?
        }
        let list = try JSONDecoder().decode(List.self, from: run(["ls","--json"]))
        let matches = (list.sessions ?? []).filter { $0.label?.hasSuffix(p.suffix) == true }
        guard matches.count < 2 else { throw Problem(L("多个会话使用相同目录标识，请在 Rex 中重命名重复项。")) }
        if let match = matches.first, launch == nil {
            // Rex keeps the session after the last window closes. Reuse it only
            // if the same kind of terminal our snapshot displays still exists.
            struct Windows: Decodable {
                struct Window: Decodable { let layers: [Layer] }
                struct Layer: Decodable { let blocks: [Block] }
                struct Block: Decodable { let creator_name: String }
                let windows: [Window]
            }
            let data = try run(["window","ls","-s",match.session_id,"--json"])
            let view = try JSONDecoder().decode(Windows.self,from:data)
            if view.windows.contains(where: { window in
                window.layers.contains { layer in
                    layer.blocks.contains { $0.creator_name == "com.superlogical.terminal" }
                }
            }) {
                return Destination(session:match.session_id)
            }
        }
        if host.isEmpty {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: p.path, isDirectory: &isDir), isDir.boolValue else {
                throw Problem(L("目录不存在，已保留项目记录\n") + p.path)
            }
        }
        let action = launch ?? .terminal
        if resumeID != nil {
            guard host.isEmpty, [.codexResume,.resume,.pi].contains(action) else { throw Problem(L("未指定会话")) }
        }
        let args = ["--json","-c",p.path] + action.arguments(local:host.isEmpty,resumeID:resumeID)
        if let match = matches.first {
            let data = try run(["window","new","-s",match.session_id,action.rawValue] + args)
            return Destination(session: match.session_id, window: try JSONDecoder().decode(Added.self, from: data).window_id)
        }
        let label = p.label(in: catalog.projects)
        let data = try run(["new","--window",action.rawValue,label.hasPrefix("-") ? "· " + label : label] + args)
        return Destination(session: try JSONDecoder().decode(Created.self, from: data).session_id)
    }
    func focus(_ dest: Destination) throws {
        if let window = dest.window {
            try run(["window","focus","-s",dest.session,window])
        }
    }
}

struct NetworkNode: Decodable {
    struct HTTPS: Decodable { let state: String; let url: String? }
    let state: String
    let https: HTTPS?
    let auth_url, dns_name, error: String?
    let allow_tailnet_members: Bool?
    var needsHTTPSCertificates: Bool {
        error?.localizedCaseInsensitiveContains("https certificates are off") == true
    }
    var awaitingHTTPS: Bool {
        state == "running" && pairingAddress == nil && error == nil
    }
    var pairingAddress: String? {
        guard https?.state == "available", let url = https?.url, Self.validEndpoint(url) else { return nil }
        return url
    }
    var login: URL? {
        guard state == "needs_login", let raw = auth_url, let url = URL(string:raw),
              url.scheme == "https", url.user == nil, url.password == nil else { return nil }
        return url
    }
    static func validName(_ value:String) -> Bool {
        value.range(of:"^[A-Za-z0-9][A-Za-z0-9-]{0,62}$",options:.regularExpression) != nil && !value.hasSuffix("-")
    }
    static func validEndpoint(_ value:String) -> Bool {
        guard let url = URLComponents(string:value), url.scheme == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path == "" || url.path == "/" else { return false }
        return true
    }
}

extension Rex {
    func network(_ action:[String] = []) throws -> NetworkNode {
        struct Response: Decodable { let tailscale: NetworkNode }
        let data = try run(action.isEmpty ? ["server","status","--json"] : ["server","tailscale"] + action + ["--json"])
        let decoder = JSONDecoder()
        if let result = try? decoder.decode(Response.self,from:data) { return result.tailscale }
        return try decoder.decode(NetworkNode.self,from:data)
    }
    func addHost(_ name:String,_ endpoint:String) throws {
        guard NetworkNode.validName(name), NetworkNode.validEndpoint(endpoint) else {
            throw Problem(L("请填写有效主机名和对方的 Tailscale HTTPS 地址。"))
        }
        try run(["hosts","add",name,endpoint])
    }
}

extension Rex {
    // Read process names only. Route launchers can sit above the actual CLI,
    // and idle MCP servers can remain under it for the entire session.
    static func nestedJob(pid:pid_t, agent:String) -> String? {
        let shells:Set<String> = ["sh","bash","zsh","fish","dash","ksh","tcsh","nu"]
        let agents = ["codex":"Codex","claude":"Claude","claude-code":"Claude","pi":"Pi",
                      "codex-auto":"Codex","claude-auto":"Claude","pi-auto":"Pi"]
        var queue = [pid]
        var visited = Set<pid_t>()
        var foundMain = false
        while let current = queue.popLast() {
            guard current > 1, visited.insert(current).inserted, visited.count <= 512 else { return agent }
            var name = [CChar](repeating:0,count:256)
            guard proc_name(current,&name,UInt32(name.count)) > 0 else {
                if current == pid { return agent }
                continue
            }
            let process = String(cString:name).lowercased()
            if current != pid && shells.contains(process) { return process }
            if let cli = agents[process] {
                if cli != agent || foundMain { return cli }
                foundMain = true
            } else if process == "node" && agent == "Pi" {
                foundMain = true
            }
            var children = [pid_t](repeating:0,count:128)
            let count = proc_listchildpids(current,&children,Int32(children.count * MemoryLayout<pid_t>.stride))
            guard count >= 0 && count < children.count else { return agent }
            queue.append(contentsOf:children.prefix(Int(count)))
        }
        return nil
    }

    // Re-read the foreground PID and status on the closing call, even after
    // inspecting local descendants. Remote PIDs never identify local processes.
    static let checkClose = programIdentity + "\n" + #"""
    local a=rex.args
    -- Only an explicit idle report from this foreground process can waive
    -- confirmation. A different or busy report in the same pane takes priority.
    local function idleAgent(top,status,app)
      if not app or not top.pid then return false end
      local idle=false
      for _,r in ipairs(status and status.records or {}) do
        if r.state~="idle" then return false end
        if r.owner and r.owner.pid==top.pid and (agent(r.effective_app) or agent(r.app))==app then
          idle=true
        end
      end
      return idle
    end
    local v=assert(rex.call("session.attach",{session_id=a.sid})).view
    local jobs,inspect={},{}
    local found=false
    for _,w in ipairs(v.windows or {}) do
      if w.window_id==a.wid then
        for _,layer in ipairs(w.layers or {}) do
          for _,b in ipairs(layer.blocks or {}) do
            if not a.bid or b.block_id==a.bid then
              found=true
              if b.creator_name=="com.superlogical.terminal" then
                local ref={session_id=a.sid,block_id=b.block_id}
                local proc=assert(rex.call("com.superlogical.terminal.process",ref))
                if not proc.last_exit then
                  local top=proc.foreground or proc.child
                  if not top then return {unknown=true} end
                  local status=rex.call("com.superlogical.terminal.program_status",ref)
                  local app=foregroundAgent(proc,status)
                  if app or not atPrompt(proc) then
                    if not idleAgent(top,status,app) then
                      table.insert(jobs,app or top.name or "command")
                    elseif a.checked and not a.checked:find(","..top.pid..",",1,true) then
                      table.insert(inspect,{pid=top.pid,app=app})
                    end
                  else
                    for _,r in ipairs(status and status.records or {}) do
                      if r.state=="working" or r.state=="blocked" then
                        table.insert(jobs,agent(r.effective_app) or agent(r.app) or r.effective_app or r.app or "Agent")
                        break
                      end
                    end
                  end
                end
              end
            end
          end
        end
      end
    end
    if not found then return {missing=true} end
    if #jobs>0 and not a.confirmed then return {jobs=jobs} end
    if #inspect>0 and not a.confirmed then return {inspect=inspect} end
    if a.bid then
      assert(rex.call("block.close",{session_id=a.sid,block_id=a.bid,keep_last=true}))
    else
      assert(rex.call("session.close_window",{session_id=a.sid,window_id=a.wid}))
    end
    return {closed=true}
    """#

    func close(session:String, tab:String, block:String? = nil, confirmed:Bool = false) throws -> [String] {
        struct Probe: Decodable { let pid:pid_t; let app:String }
        struct Result: Decodable { let jobs: [String]?; let closed, missing: Bool?; let inspect:[Probe]? }
        var args = ["do","-e",Self.checkClose,"--json","sid="+session,"wid="+tab]
        if let block { args.append("bid="+block) }
        if confirmed { args.append("confirmed=true") }
        let inspectLocal = host.isEmpty && !confirmed
        var result = try JSONDecoder().decode(Result.self,from:run(args + (inspectLocal ? ["checked=none"] : [])))
        if let probes = result.inspect {
            let busy = probes.compactMap { probe -> String? in
                guard let job = Self.nestedJob(pid:probe.pid,agent:probe.app) else { return nil }
                return job == probe.app ? job : probe.app + " · " + job
            }
            if !busy.isEmpty { return busy }
            let checked = probes.map { String($0.pid) }.joined(separator:",")
            result = try JSONDecoder().decode(Result.self,from:run(args + ["checked=," + checked + ","]))
            if let changed = result.inspect { return changed.map(\.app) }
        }
        if let jobs = result.jobs { return jobs }
        guard result.closed == true || result.missing == true else { throw Problem(L("未能读取前台进程，已保留终端，请稍后重试。")) }
        return []
    }
}

extension Rex {
    // Target the selected pane, even when another client has changed Rex's focus.
    // Only a top-level interactive zsh at a fresh prompt may receive input.
    static let runHere = #"""
    local a=rex.args
    local view=assert(rex.call("session.attach",{session_id=a.sid})).view
    local found=false
    for _,w in ipairs(view.windows or {}) do
      if w.window_id==a.wid then
        for _,layer in ipairs(w.layers or {}) do
          for _,b in ipairs(layer.blocks or {}) do
            if b.block_id==a.bid and b.creator_name=="com.superlogical.terminal" then found=true end
          end
        end
      end
    end
    if not found then return {state="missing"} end
    local ref={session_id=a.sid,block_id=a.bid}
    local function idle()
      local p=assert(rex.call("com.superlogical.terminal.process",ref))
      local fg,child=p.foreground,p.child
      if not p.last_exit and fg and child and fg.name=="zsh" and not fg.script and
         (fg.pid==child.pid or (child.name=="login" and #(p.ancestors or {})==1)) then return fg.pid end
    end
    local pid=idle()
    if not pid then return {state="busy"} end
    local status=assert(rex.call("com.superlogical.terminal.program_status",ref))
    for _,r in ipairs(status.records or {}) do
      if r.state=="working" or r.state=="blocked" then return {state="busy"} end
    end
    local modes=assert(rex.call("com.superlogical.terminal.modes",ref))
    local paste=false
    for _,m in ipairs(modes.modes or {}) do
      if m.name=="bracketed_paste" and m.set then paste=true end
    end
    if not paste or modes.screen~="primary" then return {state="busy"} end
    local screen=assert(rex.call("com.superlogical.terminal.format",
      {session_id=a.sid,block_id=a.bid,format="text"}))
    -- Starship can pad the prompt with non-breaking spaces.
    local text=screen.content:gsub(string.char(194,160)," "):gsub("%s+$","")
    local line=text:match("([^\n]*)$") or ""
    if not (line:match("^%s*❯$") or line:match("^[^❯%%$]*[%%$]$")) then
      return {state="input"}
    end
    if idle()~=pid then return {state="busy"} end
    -- Meta-Q saves an unfinished line on the zsh line editor's buffer stack.
    assert(rex.call("block.method",
      {session_id=a.sid,block_id=a.bid,method="write",args={data="\027q"..a.command.."\r"}}))
    return {state="sent"}
    """#

    enum LaunchPlacement { case currentPane, newTab }

    func launchHere(_ launch:Launch, session:String, tab:String, block:String) throws -> LaunchPlacement {
        guard launch != .terminal else { throw Problem(L("请用 ⌘T 新建终端。")) }
        struct Reply:Decodable {
            enum State:String,Decodable { case sent, missing, input, busy }
            let state:State
        }
        // Match the short command a user would type at this prompt. The login
        // shell provides the route launchers and preserves user overrides.
        // An existing zsh pane may predate cl. Decide before running the agent
        // so a nonzero exit cannot trigger a second launch.
        let command = launch == .claudeLast
            ? "if (( $+functions[cl] || $+aliases[cl] )); then cl; else cc --continue; fi"
            : launch.short
        let args = try JSONEncoder().encode(["sid":session,"wid":tab,"bid":block,"command":command])
        let result = try run(["do","-e",Self.runHere,"--json","--args",String(decoding:args,as:UTF8.self)])
        switch try JSONDecoder().decode(Reply.self,from:result).state {
        case .sent: return .currentPane
        case .missing: throw Problem(L("当前分屏已关闭，请重新选择终端。"))
        // Only explicit pre-write refusals are safe to retry in a new tab.
        case .input, .busy: return .newTab
        }
    }
}
