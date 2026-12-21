import Foundation
import Darwin
import CryptoKit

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
        if let resumeID {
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
    var title: String
    let state: String
    let stamp: String
    let block: String?
    let tiles: [Tile]?
    let agent: String?
    var serverLabel: String?
    var task: String?
    var terminalTitle: String?
    var liveAgents: [String:String]?
    struct Report: Decodable, Equatable {
        let state, stamp: String
        let task: String?
    }
    var reports: [String:Report]?
    var claudePIDs: [String:Int32]?
    var claudeSessions: [String:UUID]?
    var codexPIDs: [String:Int32]?
    var codexSessions: [String:UUID]?
    var codexWaitingForWriter: [String:Bool]?
    var piPIDs: [String:Int32]?
    var piSessions: [String:UUID]?

    func sessionID(in pane:String) -> UUID? {
        switch liveAgents?[pane] {
        case "Claude": claudeSessions?[pane]
        case "Codex": codexSessions?[pane]
        case "Pi": piSessions?[pane]
        default: nil
        }
    }

    // A tab title or status can outlive a process or belong to a different split.
    func foregroundAgent(in selectedBlock: String? = nil) -> String? {
        guard let id = selectedBlock ?? block else { return nil }
        return liveAgents?[id]
    }

    func agentWorking(in selectedBlock:String? = nil) -> Bool {
        guard let id = selectedBlock ?? block, let agent = liveAgents?[id] else { return false }
        return (agent == "Claude" || agent == "Codex" || agent == "Pi") && reports?[id]?.state == "working"
    }

    func hasReadCompletion(in pane:String, read:[String:String]) -> Bool {
        guard let report = reports?[pane], report.state == "done", !report.stamp.isEmpty else { return false }
        let seen = read[pane] ?? (liveAgents?.count == 1 ? read[id] : nil)
        return seen == report.stamp
    }

    func readCompletions(_ read:[String:String]) -> [String:String] {
        var result = [String:String]()
        for (pane,agent) in liveAgents ?? [:] where hasReadCompletion(in:pane,read:read) {
            if let report = reports?[pane] { result[pane] = agent + "|" + report.stamp }
        }
        return result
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
    func topic(in pane: String?) -> String? {
        guard let pane, liveAgents?[pane] != nil else { return topic }
        // Never borrow another split's task or terminal title.
        var focused = self
        if pane != block || reports != nil { focused.task = reports?[pane]?.task }
        if pane != block { focused.terminalTitle = nil }
        return focused.topic
    }
    var displayTitle: String { topic ?? title }

    static let spinnerFrames = Array("⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏")
    static func withoutSpinner(_ title:String) -> String {
        guard let first = title.first, spinnerFrames.contains(first),
              title.dropFirst().first == " " else { return title }
        return String(title.dropFirst(2))
    }

    // Rex has only one window label, even when the window contains several agents.
    var sharedTitle: String? {
        guard let block, let app = foregroundAgent(), (tiles?.count ?? 1) == 1,
              liveAgents?.count == 1, codexWaitingForWriter?[block] != true else { return nil }
        var focused = self
        let report = reports?[block]
        focused.task = ["blocked","error"].contains(report?.state) && app != "Pi" ? nil : report?.task
        guard let topic = focused.reportedTopic else { return title == app ? app : nil }
        let line = Self.withoutSpinner(topic).components(separatedBy:.newlines)[0]
            .components(separatedBy:.controlCharacters).joined(separator:" ").trimmingCharacters(in:.whitespaces)
        return line.isEmpty ? nil : String(line.unicodeScalars.prefix(120))
    }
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
    // A Route supervisor or shell can own the terminal's foreground group.
    static let piRegistry = "Library/Application Support/Rex Projects/Pi/sessions"
    mutating func matchClaudeSessions(home:URL = FileManager.default.homeDirectoryForCurrentUser) {
        matchRegistrations(home.appendingPathComponent(".claude/sessions"),pids:\.claudePIDs,ids:\.claudeSessions)
    }
    mutating func matchPiSessions(home:URL = FileManager.default.homeDirectoryForCurrentUser) {
        matchRegistrations(home.appendingPathComponent(Self.piRegistry),pids:\.piPIDs,ids:\.piSessions)
    }
    private mutating func matchRegistrations(_ directory:URL,pids pidKey:KeyPath<Tab,[String:Int32]?>,
                                             ids idKey:WritableKeyPath<Tab,[String:UUID]?>) {
        let tabs = (sessions ?? []).flatMap { $0.tabs ?? [] }
        let pids = Set(tabs.flatMap { $0[keyPath:pidKey]?.values.map { $0 } ?? [] })
        guard !pids.isEmpty else { return }
        struct Registration:Decodable { let pid:Int32; let sessionId:UUID }
        let keys:Set<URLResourceKey> = [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:Array(keys))) ?? []
        var ids = [Int32:Set<UUID>]()
        for file in files where file.pathExtension == "json" {
            guard let pid = Int32(file.deletingPathExtension().lastPathComponent), pid > 0 else { continue }
            let group = getpgid(pid)
            guard group > 0, pids.contains(group) || pids.contains(pid),
                  let attrs = try? file.resourceValues(forKeys:keys), attrs.isRegularFile == true,
                  attrs.isSymbolicLink == false, let size = attrs.fileSize, size <= 262144,
                  let data = try? Data(contentsOf:file),
                  let record = try? JSONDecoder().decode(Registration.self,from:data), record.pid == pid else { continue }
            ids[group,default:[]].insert(record.sessionId)
            ids[pid,default:[]].insert(record.sessionId)
        }
        guard var sessions else { return }
        for i in sessions.indices {
            guard var tabs = sessions[i].tabs else { continue }
            for j in tabs.indices {
                tabs[j][keyPath:idKey] = tabs[j][keyPath:pidKey]?.compactMapValues {
                    guard let matches = ids[$0], matches.count == 1 else { return nil }
                    return matches.first
                }
            }
            sessions[i].tabs = tabs
        }
        self.sessions = sessions
    }
    // A fork can have the exact same title as its source. Match the open
    // writer lock in this pane's foreground process group, never a stale file.
    mutating func matchCodexSessions(home:URL = FileManager.default.homeDirectoryForCurrentUser) {
        guard var sessions else { return }
        let root = home.appendingPathComponent(".codex/thread-writer-locks").resolvingSymlinksInPath()
        for i in sessions.indices {
            guard var tabs = sessions[i].tabs else { continue }
            for j in tabs.indices {
                tabs[j].codexSessions = tabs[j].codexPIDs?.compactMapValues { pid in
                    Self.codexWriter(pid,root:root)
                }
            }
            sessions[i].tabs = tabs
        }
        self.sessions = sessions
    }

    private static func codexWriter(_ group:pid_t,root:URL) -> UUID? {
        guard group > 0 else { return nil }
        var pids = [pid_t](repeating:0,count:256)
        let n = pids.withUnsafeMutableBytes { proc_listpgrppids(group,$0.baseAddress,Int32($0.count)) }
        guard n > 0, n < pids.count else { return nil }
        var ids = Set<UUID>()
        for pid in pids.prefix(Int(n)) where pid > 0 && getpgid(pid) == group {
            var fds = [proc_fdinfo](repeating:proc_fdinfo(),count:512)
            let bytes = fds.withUnsafeMutableBytes { proc_pidinfo(pid,PROC_PIDLISTFDS,0,$0.baseAddress,Int32($0.count)) }
            guard bytes > 0 else { continue }
            for fd in fds.prefix(Int(bytes)/MemoryLayout<proc_fdinfo>.stride) where fd.proc_fdtype == PROX_FDTYPE_VNODE {
                var info = vnode_fdinfowithpath()
                guard proc_pidfdinfo(pid,fd.proc_fd,PROC_PIDFDVNODEPATHINFO,&info,Int32(MemoryLayout.size(ofValue:info))) > 0 else { continue }
                let path = withUnsafeBytes(of:&info.pvip.vip_path) { String(decoding:$0.prefix(while:{ $0 != 0 }),as:UTF8.self) }
                guard path.hasSuffix(".lock") else { continue }
                let url = URL(fileURLWithPath:path,isDirectory:false)
                if url.deletingLastPathComponent().standardizedFileURL.path == root.path,
                   let id = UUID(uuidString:url.deletingPathExtension().lastPathComponent) { ids.insert(id) }
            }
        }
        return ids.count == 1 ? ids.first : nil
    }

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

// Persist stable IDs only. The socket always comes from the current server.
struct SavedPane: Codable, Equatable {
    let host, session, tab, block:String

    func resolvedBlock(in snapshot:Snapshot) -> String? {
        guard snapshot.incomplete != true,
              let (_,window,active) = try? snapshot.terminal(.init(session:session,window:tab)) else { return nil }
        return window.tiles?.contains(where:{ $0.id == block }) == true ? block : active
    }
}

// Only remote Rex subprocesses get the private CONNECT endpoint. Local shells
// and the detached server must never inherit its short-lived credential.
final class TailnetRoutes: @unchecked Sendable {
    static let shared = TailnetRoutes()
    private let lock = NSLock()
    private var hosts = Set<String>()
    private var proxy: String?
    func setProxy(_ proxy:String?) {
        lock.withLock { self.proxy = proxy }
    }
    func update(_ saved:[Rex.SavedHost]) {
        lock.withLock { hosts = Set(saved.filter(\.isTailnet).map(\.label)) }
    }
    func environment(_ label:String) -> [String:String] {
        lock.withLock {
            guard !label.isEmpty, hosts.contains(label), let proxy else { return [:] }
            return ["HTTPS_PROXY":proxy,"https_proxy":proxy,"NO_PROXY":"","no_proxy":""]
        }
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
        return try Command.run(executable, ["--timeout", "5s"] + (host.isEmpty ? [] : ["-S", host]) + args,
                               environment:TailnetRoutes.shared.environment(host))
    }
    func hosts() throws -> [String] {
        let saved = try savedHosts()
        TailnetRoutes.shared.update(saved)
        return saved.map(\.label)
    }
    static func hostLabels(from data:Data) throws -> [String] {
        try savedHosts(from:data).map(\.label)
    }
    struct SavedHost:Decodable,Identifiable {
        var id:String { label }
        var editableAddress:String? {
            guard let endpoints, endpoints.count == 1, NetworkNode.validEndpoint(endpoints[0]) else { return nil }
            return endpoints[0]
        }
        let label:String
        let endpoints:[String]?
        var isTailnet:Bool {
            guard let endpoints, endpoints.count == 1, let url = endpoints.first,
                  NetworkNode.validEndpoint(url), let dns = URLComponents(string:url)?.host?.lowercased(),
                  dns.hasSuffix(".ts.net") else { return false }
            let labels = dns.components(separatedBy:".")
            return labels.count == 4 && labels.allSatisfy(NetworkNode.validName)
        }
    }
    static func savedHosts(from data:Data) throws -> [SavedHost] {
        struct Reply:Decodable {
            struct Entry:Decodable {
                let host:SavedHost?
                let label:String?
                let endpoints:[String]?
            }
            let hosts:[Entry]?
        }
        return try JSONDecoder().decode(Reply.self,from:data).hosts?.compactMap { row in
            row.host ?? row.label.map { SavedHost(label:$0,endpoints:row.endpoints) }
        } ?? []
    }
    func savedHosts() throws -> [SavedHost] {
        try Self.savedHosts(from:run(["hosts","--json"]))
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
              if current=="Claude" and fg.pid then
                t.claudePIDs=t.claudePIDs or {}
                t.claudePIDs[b.block_id]=fg.pid
              elseif current=="Codex" and fg.pid then
                t.codexPIDs=t.codexPIDs or {}
                t.codexPIDs[b.block_id]=fg.pid
              elseif current=="Pi" and fg.pid then
                t.piPIDs=t.piPIDs or {}
                t.piPIDs[b.block_id]=fg.pid
              end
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
              if current=="Pi" and report then
                -- Pi can overwrite OSC 7501 with an empty message, a dialog or
                -- an API error. Read only the foreground pane's own OSC title.
                if report.state=="error" or report.state=="blocked" then report.task=nil end
                local reported=rex.call("com.superlogical.terminal.title",{session_id=s.session_id,block_id=b.block_id})
                if reported and reported.owner and reported.owner.pid==fg.pid then
                  local text=reported.title or ""
                  local name=text:match("^π · (.+)$")
                  local folder=(fg.cwd or ""):match("([^/]+)/?$")
                  if not name and folder then
                    local suffix=" - "..folder
                    if text:sub(-#suffix)==suffix then name=text:sub(1,-#suffix-1):match("^π %- (.+)$") end
                  end
                  if name and #name<=1024 then report.task=name end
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
          t.serverLabel=t.title
          if t.title=="Terminal" and live[t.block] then t.title=live[t.block] end
          if next(live) then t.liveAgents=live end
          t.agent=live[t.block] or t.agent or agent(t.title)
          if live[t.block]=="Pi" and t.reports and t.reports[t.block] then
            t.task=t.reports[t.block].task
          elseif t.agent then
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
      -- A second Codex waiting for the writer lock reports idle and has no
      -- writer UUID. Inspect only potential duplicates, returning no screen text.
      local codex={}
      for _,tab in ipairs(session.tabs or {}) do
        for bid,app in pairs(tab.liveAgents or {}) do
          if app=="Codex" then table.insert(codex,{tab=tab,bid=bid}) end
        end
      end
      if #codex>1 then
        for _,pane in ipairs(codex) do
          local tab,bid=pane.tab,pane.bid
          local report=tab.reports and tab.reports[bid]
          if not report or report.state=="idle" then
            local screen=rex.call("com.superlogical.terminal.format",
              {session_id=s.session_id,block_id=bid,format="text",args={trim=true,unwrap=true}})
            local tail=screen and screen.content and screen.content:sub(-1024):gsub("%s+"," ") or ""
            if tail:find("This conversation is open in another app",1,true) and
               tail:find("Close it there and press R to continue here",1,true) then
              tab.codexWaitingForWriter=tab.codexWaitingForWriter or {}
              tab.codexWaitingForWriter[bid]=true
            end
          end
        end
      end
      if session.tabs then append(result,"sessions",session) end
    end
    return result
    """#
    func snapshot(syncTitlesFor projects:[Project]? = nil) throws -> Snapshot {
        var snapshot = try JSONDecoder().decode(Snapshot.self, from: run(["do","-e",Self.query,"--json"]))
        if host.isEmpty {
            snapshot.matchClaudeSessions()
            snapshot.matchCodexSessions()
            snapshot.matchPiSessions()
            reconcileTitles(&snapshot, projects:projects)
        }
        return snapshot
    }

    // Other Rex clients see the server's window label. Remember only a digest
    // and the original launch label so manual renames always take precedence.
    func reconcileTitles(_ snapshot:inout Snapshot, projects:[Project]?, defaults:UserDefaults = .standard) {
        let key = "rex.windowTitles"
        let saved = defaults.dictionary(forKey:key) as? [String:String] ?? [:]
        guard projects != nil || !saved.isEmpty else { return }
        let suffixes = Set((projects ?? []).map(\.suffix))
        let publish = projects != nil && snapshot.incomplete != true
        var next = saved
        var live = Set<String>()
        func digest(_ label:String) -> String {
            Data(SHA256.hash(data:Data(label.utf8))).base64EncodedString()
        }
        for i in snapshot.sessions?.indices ?? 0..<0 {
            guard let session = snapshot.sessions?[i], var tabs = session.tabs else { continue }
            let managed = publish && suffixes.contains(where:session.label.hasSuffix)
            for j in tabs.indices {
                let id = tabs[j].id, label = tabs[j].serverLabel ?? tabs[j].title
                var base = label
                live.insert(id)
                let parts = saved[id]?.split(separator:":",maxSplits:1)
                if let parts, parts.count == 2, parts[1] == digest(label) {
                    base = String(parts[0])
                    tabs[j].title = base == "Terminal" ? tabs[j].foregroundAgent() ?? base : base
                } else { next.removeValue(forKey:id) }
                guard managed, Launch(rawValue:base) != nil else { continue }
                let wanted = tabs[j].sharedTitle ?? base
                guard wanted != label, replaceTitle(session.id,id,from:label,to:wanted) else { continue }
                next[id] = wanted == base ? nil : base + ":" + digest(wanted)
            }
            snapshot.sessions?[i].tabs = tabs
        }
        if publish {
            next = next.filter { live.contains($0.key) }
            if next != saved { defaults.set(next,forKey:key) }
        }
    }

    private func replaceTitle(_ session:String,_ window:String,from old:String,to label:String) -> Bool {
        let script = #"""
        local a=rex.args
        local v=assert(rex.call("session.attach",{session_id=a.sid})).view
        for _,w in ipairs(v.windows or {}) do
          if w.window_id==a.wid and w.label==a.old then
            assert(rex.call("session.set_window_label",{session_id=a.sid,window_id=a.wid,label=a.label}))
            return {changed=true}
          end
        end
        return {changed=false}
        """#
        // Keep task names out of the command line.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:url) }
        guard let args = try? JSONEncoder().encode(["sid":session,"wid":window,"old":old,"label":label]),
              FileManager.default.createFile(atPath:url.path,contents:args,attributes:[.posixPermissions:0o600]),
              let data = try? run(["do","-e",script,"--json","--args","@"+url.path]) else { return false }
        return (try? JSONDecoder().decode([String:Bool].self,from:data))?["changed"] == true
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
            guard [.codexResume,.resume,.pi].contains(action) else { throw Problem(L("未指定会话")) }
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
    let auth_url, dns_name, error, proxy: String?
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
        if host.isEmpty, executable == Self.binary, TailnetClient.available {
            return try TailnetClient.network(action,rex:self)
        }
        return try serverNetwork(action)
    }
    func serverNetwork(_ action:[String] = []) throws -> NetworkNode {
        struct Response: Decodable { let tailscale: NetworkNode }
        let data = try run(action.isEmpty ? ["server","status","--json"] : ["server","tailscale"] + action + ["--json"])
        let decoder = JSONDecoder()
        if let result = try? decoder.decode(Response.self,from:data) { return result.tailscale }
        return try decoder.decode(NetworkNode.self,from:data)
    }
    static func hostChange(_ original:String,to label:String?,address:String?) throws -> [String] {
        guard !original.isEmpty, !original.hasPrefix("-") else { throw Problem(L("主机名无效")) }
        guard let label else { return ["hosts","remove",original] }
        guard NetworkNode.validName(label) else { throw Problem(L("主机名无效")) }
        var args = ["hosts","edit",original]
        if original != label { args += ["--label",label] }
        if let address {
            guard NetworkNode.validEndpoint(address) else { throw Problem(L("请填写有效主机名和对方的 Tailscale HTTPS 地址。")) }
            args += ["--endpoint",address]
        }
        return args
    }
    func addHost(_ name:String,_ endpoint:String) throws {
        guard NetworkNode.validName(name), NetworkNode.validEndpoint(endpoint) else {
            throw Problem(L("请填写有效主机名和对方的 Tailscale HTTPS 地址。"))
        }
        try run(["hosts","add",name,endpoint])
        _ = try? hosts()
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
    -- Revalidate each read completion against the live report on every pass.
    -- A new task, another pane or a newer completion cannot reuse its waiver.
    local function canCloseAgent(top,status,app,seen)
      if not app or not top.pid then return false end
      local matched=false
      for _,r in ipairs(status and status.records or {}) do
        local own=r.owner and r.owner.pid==top.pid and (agent(r.effective_app) or agent(r.app))==app
        if r.state~="idle" then
          if r.state~="done" or not own or not r.updated_at or r.updated_at==""
             or seen~=app.."|"..r.updated_at then return false end
        end
        if own then matched=true end
      end
      return matched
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
                    if not canCloseAgent(top,status,app,a["read_"..b.block_id]) then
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

    func close(session:String, tab:String, block:String? = nil, readCompletions:[String:String] = [:], confirmed:Bool = false) throws -> [String] {
        struct Probe: Decodable { let pid:pid_t; let app:String }
        struct Result: Decodable { let jobs: [String]?; let closed, missing: Bool?; let inspect:[Probe]? }
        var args = ["do","-e",Self.checkClose,"--json","sid="+session,"wid="+tab]
        if let block { args.append("bid="+block) }
        for (pane,completion) in readCompletions where block == nil || block == pane {
            args.append("read_" + pane + "=" + completion)
        }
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
