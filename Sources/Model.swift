import SwiftUI
import AppKit

@MainActor
final class Model: ObservableObject {
    @Published var catalog = Catalog()
    @Published var snapshots: [String:Snapshot] = [:] {
        didSet {
            for host in Set(oldValue.keys).union(snapshots.keys) where oldValue[host] != snapshots[host] {
                let projects = host.isEmpty ? catalog.projects : remotes[host]?.projects ?? []
                notifications.update(host:host,snapshot:snapshots[host],projects:projects)
            }
        }
    }
    private let notifications = AgentNotifications()
    private var pendingNotification: (host:String,id:String)?
    private var agentStreams = [String:Task<Void,Never>]()
    @Published var remotes: [String:Catalog] = [:]
    @Published var hosts: [String] = []
    @Published var errors: [String:String] = [:]
    @Published var notice = ""
    @Published var busy = false
    @Published private(set) var installingServer = false
    @Published private(set) var installError = ""

    func installServer() async {
        guard !installingServer, !Rex.available else { return }
        installingServer = true
        installError = ""
        defer { installingServer = false }
        do {
            guard let script = Bundle.main.path(forResource:"install-server",ofType:"sh") else {
                throw CocoaError(.fileNoSuchFile)
            }
            _ = try await Task.detached(priority:.utility) {
                try Command.run("/bin/zsh",["-f",script],timeout:240)
            }.value
            guard Rex.available else { throw CocoaError(.fileNoSuchFile) }
            if notice == L("未找到终端服务。请在「设置 → 通用」中安装。") { notice = "" }
            refresh(full:true)
        } catch {
            installError = L("终端服务安装失败。请检查网络和可用空间，或更新应用后重试。")
        }
    }
    @Published private(set) var closing: CloseTarget?
    private var refreshVersion: [String:Int] = [:]
    @Published var collapsed = Set(UserDefaults.standard.stringArray(forKey: "collapsed") ?? [])
    @Published var connected = Set(UserDefaults.standard.stringArray(forKey: "connected") ?? [])
    @Published var read = UserDefaults.standard.dictionary(forKey: "read") as? [String:String] ?? [:]
    private var updating = Set<String>()
    private var pendingRefresh = [String:Bool]()
    private var agentUpdates = [String:Task<Void,Never>]()
    private var scanning = false
    private var writable = false
    struct Selection: Hashable {
        let host, session, tab, block, socket: String
    }
    @Published private(set) var retained: [Selection] = []
    @Published var selected: Selection? {
        didSet {
            guard let s = selected else { retained.removeAll(); return }
            // Keep a bounded set of live Ghostty surfaces and streams. SwiftUI identifies
            // the pane by its tab, so moving to the front never recreates it.
            retained.removeAll { $0.host == s.host && $0.tab == s.tab }
            retained.insert(s,at:0)
            if retained.count > 5 { retained.removeLast() }
        }
    }
    private var focusTask: Task<Void,Never>?
    private let focusQueue = DispatchQueue(label:"rex.window.focus",qos:.userInitiated)
    @Published var zoomedBlock: String?
    @Published var searchRequest = 0
    @Published var sidebarSearchRequest = 0
    @Published private(set) var history: [SavedSession] = []
    private var indexing: Task<Void,Never>?

    func refreshHistory() {
        indexing?.cancel()
        let paths = Set(catalog.projects.map(\.path))
        indexing = Task {
            let reader = Task.detached(priority:.utility) { SavedSession.read(paths:paths) }
            let result = await withTaskCancellationHandler(operation: { await reader.value }, onCancel: { reader.cancel() })
            if !Task.isCancelled && result != history { history = result }
        }
    }
    @Published var recent = UserDefaults.standard.stringArray(forKey:"recentProjects") ?? []
    private var lastTab: [String:String] = [:]
    var allHosts: [String] { [""] + connected.sorted() }

    init() {
        do {
            if FileManager.default.fileExists(atPath: Catalog.file.path) {
                catalog = try Catalog.load(Catalog.file)
            }
            let previous = catalog
            catalog.pinHome()
            if catalog != previous { try catalog.save() }
            writable = true
        } catch { notice = L("读取失败，已停止写入。%@", error.localizedDescription) }
    }

    func update(_ value: Catalog) {
        guard writable, value != catalog else { return }
        do { try value.save(); catalog = value }
        catch { notice = error.localizedDescription }
    }
    func change(_ edit: (inout Catalog) throws -> Void) {
        var value = catalog
        do { try edit(&value); update(value) }
        catch { notice = error.localizedDescription }
    }
    func scan() {
        guard !scanning else { return }
        scanning = true
        let before = catalog
        Task {
            let scanned = await Task.detached(priority: .utility) {
                var result = before
                result.scan()
                return result
            }.value
            scanning = false
            if catalog == before { update(scanned) } else { scan() }
        }
    }
    // The workspace can be closed while the menu bar app and agents stay alive.
    func monitorAgents() {
        for host in agentStreams.keys where !allHosts.contains(host) {
            agentStreams.removeValue(forKey:host)?.cancel()
            if pendingNotification?.host == host { pendingNotification = nil }
        }
        for host in allHosts where agentStreams[host] == nil {
            agentStreams[host] = Task { [weak self] in
                await Rex(host).watchAgents { [weak self] in await self?.agentChanged(host) }
            }
        }
    }

    // A burst often contains both a new foreground process and its OSC report.
    // Coalesce from the first event so continuous updates cannot starve the UI.
    func agentChanged(_ host:String) {
        guard agentUpdates[host] == nil, allHosts.contains(host) else { return }
        agentUpdates[host] = Task { [weak self] in
            try? await Task.sleep(for:.milliseconds(45))
            guard !Task.isCancelled, let self else { return }
            agentUpdates[host] = nil
            refreshHost(host, full:false)
        }
    }

    func refresh(full: Bool) {
        if full { scan() }
        for host in allHosts { refreshHost(host,full:full) }
    }

    private func refreshHost(_ host:String,full:Bool) {
        guard allHosts.contains(host), closing?.host != host else { return }
        guard updating.insert(host).inserted else {
            // An in-flight snapshot can predate the event. Always catch up once.
            pendingRefresh[host] = full || pendingRefresh[host] == true
            return
        }
        let version = refreshVersion[host,default:0]
        let rex = Rex(host)
        Task {
            defer {
                updating.remove(host)
                if let again = pendingRefresh.removeValue(forKey:host) {
                    refreshHost(host,full:again)
                }
            }
            do {
                let snapshot = try await Task.detached(priority:.utility) { try rex.snapshot() }.value
                guard allHosts.contains(host), version == refreshVersion[host,default:0] else { return }
                if snapshots[host] != snapshot { snapshots[host] = snapshot }
                if let pending = pendingNotification, pending.host == host, !busy, snapshot.incomplete != true {
                    pendingNotification = nil
                    if let entry = agentList.entries.first(where:{
                        $0.host == host && $0.group == .blocked && $0.notificationID(snapshot.instance) == pending.id
                    }) { openAgent(entry) }
                }
                // A command may exit independently of the close button. Never reconnect
                // to a removed window, or keep a removed split as the selected pane.
                if !busy, snapshot.endpoint != nil, snapshot.incomplete != true {
                    let sessions = snapshot.sessions ?? []
                    if let current = selected, current.host == host {
                        if let session = sessions.first(where:{ $0.id == current.session }) {
                            if let tab = session.tabs?.first(where:{ $0.id == current.tab }) {
                                if let block = tab.block, block != current.block,
                                   let tiles = tab.tiles, !tiles.contains(where:{ $0.id == current.block }) {
                                    zoomedBlock = nil
                                    selected = current.withBlock(block)
                                }
                            } else if !openKnown(host,session,nil) { selected = nil }
                        } else { selected = nil }
                    }
                    let live = Set(sessions.flatMap { $0.tabs ?? [] }.map(\.id))
                    let kept = retained.filter { $0.host != host || live.contains($0.tab) }
                    if kept != retained { retained = kept }
                }
                if errors[host] != nil { errors[host] = nil }
                if host.isEmpty { restoreNetwork(snapshot) }
                if full || (!host.isEmpty && remotes[host] == nil) { refreshMetadata(host) }
            } catch {
                guard allHosts.contains(host), version == refreshVersion[host,default:0] else { return }
                snapshots[host] = nil
                if pendingNotification?.host == host { pendingNotification = nil }
                errors[host] = error.localizedDescription
            }
        }
    }

    private var loadingMetadata = Set<String>()
    private func refreshMetadata(_ host:String) {
        guard loadingMetadata.insert(host).inserted else { return }
        Task {
            defer { loadingMetadata.remove(host) }
            if host.isEmpty {
                if let labels = await Task.detached(priority:.utility,operation:{ try? Rex().hosts() }).value,
                   hosts != labels { hosts = labels }
            } else {
                let catalog = await Task.detached(priority:.utility) { try? Rex(host).catalog() }.value
                if connected.contains(host), remotes[host] != catalog { remotes[host] = catalog }
            }
        }
    }

    private var lastInstance: String?
    private func restoreNetwork(_ snap:Snapshot) {
        guard let id = snap.instance, lastInstance != id else { return }
        lastInstance = id
        let settings = UserDefaults.standard
        guard snap.network == "disabled", settings.bool(forKey:"tailEnabled"),
              settings.string(forKey:"tailStartedOn") != id,
              let name = settings.string(forKey:"tailName"), NetworkNode.validName(name) else { return }
        settings.set(id,forKey:"tailStartedOn")
        Task {
            do {
                _ = try await Task.detached { try Rex().network(["on","--hostname",name]) }.value
            } catch { notice = L("Tailscale 未恢复，请从主机菜单检查连接。") }
        }
    }

    func toggleHost(_ host: String) {
        if !connected.insert(host).inserted {
            connected.remove(host)
            refreshVersion[host,default:0] += 1
            agentUpdates.removeValue(forKey:host)?.cancel()
            pendingRefresh[host] = nil
            retained.removeAll { $0.host == host }
            if selected?.host == host { selected = nil }
            snapshots[host] = nil
            remotes[host] = nil
        }
        UserDefaults.standard.set(Array(connected), forKey: "connected")
        monitorAgents()
        refresh(full: true)
    }
    func fold(_ key: String) {
        if !collapsed.insert(key).inserted { collapsed.remove(key) }
        UserDefaults.standard.set(Array(collapsed), forKey: "collapsed")
    }

    func openAgentNotification(host:String,id:String) {
        // Validate against a fresh snapshot, including on cold launch.
        guard allHosts.contains(host) else { return }
        pendingNotification = (host,id)
        refreshHost(host,full:false)
    }

    func openAgent(_ entry:AgentEntry) {
        guard !busy, let target = agentTarget(entry) else { return }
        display(target,stamp:entry.tab.stamp,focusBlock:true)
    }

    func agentTarget(_ entry:AgentEntry) -> Selection? {
        guard let snapshot = snapshots[entry.host], let socket = snapshot.endpoint,
              socket.hasPrefix("/"), !socket.contains(":"),
              let session = snapshot.sessions?.first(where: { $0.id == entry.session.id }),
              let tab = session.tabs?.first(where: { $0.id == entry.tab.id }),
              tab.liveAgents?[entry.block] == entry.agent else { return nil }
        return Selection(host:entry.host,session:session.id,tab:tab.id,block:entry.block,socket:socket)
    }

    private func display(_ selection:Selection, stamp:String,focusBlock:Bool = false) {
        zoomedBlock = nil
        selected = selection
        if selection.host.isEmpty, let p = currentProject, recent.first != p.path {
            recent = [p.path] + recent.filter { $0 != p.path }.prefix(7)
            UserDefaults.standard.set(recent,forKey:"recentProjects")
        }
        lastTab[selection.host + "|" + selection.session] = selection.tab
        if let report = currentSession?.tabs?.first(where: { $0.id == selection.tab })?.reports?[selection.block],
           report.state == "done", read[selection.block] != report.stamp {
            read[selection.block] = report.stamp
            UserDefaults.standard.set(read,forKey:"read")
        }
        if read[selection.tab] != stamp {
            read[selection.tab] = stamp
            UserDefaults.standard.set(read,forKey:"read")
        }
        focusTask?.cancel()
        focusTask = Task { [weak self] in
            try? await Task.sleep(for:.milliseconds(70))
            guard !Task.isCancelled, let self, self.selected?.tab == selection.tab, self.selected?.host == selection.host else { return }
            let focusPane = focusBlock && self.selected == selection
            self.focusQueue.async {
                do {
                    let rex = Rex(selection.host)
                    try rex.focus(.init(session:selection.session,window:selection.tab))
                    if focusPane { try rex.run(["focus","-s",selection.session,selection.block]) }
                }
                catch {
                    Task { @MainActor in
                        if self.selected?.tab == selection.tab { self.refresh(full:false) }
                    }
                }
            }
        }
    }

    private func openKnown(_ host:String,_ s:Session,_ tab:Tab?) -> Bool {
        guard let snapshot = snapshots[host], let socket = snapshot.endpoint, socket.hasPrefix("/"), !socket.contains(":"),
              let tabs = s.tabs else { return false }
        let saved = lastTab[host + "|" + s.id]
        guard let t = tab ?? tabs.first(where:{ $0.id == saved }) ?? tabs.first(where:{ $0.id == s.active }) ?? tabs.first,
              let block = t.block else { return false }
        let active = retained.first { $0.host == host && $0.tab == t.id && (t.tiles ?? []).map(\.id).contains($0.block) }
        display(active ?? Selection(host:host,session:s.id,tab:t.id,block:block,socket:socket),stamp:t.stamp)
        return true
    }

    func quickLaunch(_ action:Launch) {
        guard !busy, let current = selected, let project = currentProject else { return }
        if action == .terminal {
            open(current.host,project:project,launch:action)
            return
        }
        busy = true
        notice = ""
        Task {
            do {
                let placement = try await Task.detached(priority:.userInitiated) {
                    try Rex(current.host).launchHere(action,session:current.session,tab:current.tab,block:current.block)
                }.value
                // Release the launch gate before open() takes ownership of it.
                busy = false
                guard selected == current else { return }
                switch placement {
                case .currentPane:
                    NotificationCenter.default.post(name:.focusRexTerminal,object:current.block)
                case .newTab:
                    open(current.host,project:project,launch:action)
                }
            } catch {
                busy = false
                if selected == current { notice = error.localizedDescription }
            }
        }
    }

    func open(_ host: String, project: Project? = nil, launch: Launch? = nil, session: Session? = nil, tab: Tab? = nil, resumeID:UUID? = nil) {
        guard !busy else { return }
        let list = host.isEmpty ? catalog : remotes[host] ?? Catalog()
        notice = ""
        if launch == nil {
            if let session, openKnown(host,session,tab) { return }
            if let project, let matches = snapshots[host]?.sessions?.filter({ $0.label.hasSuffix(project.suffix) }),
               matches.count == 1, openKnown(host,matches[0],nil) { return }
        }
        let previous = lastTab
        busy = true
        notice = ""
        Task {
            defer { busy = false }
            do {
                let (snapshot,selection,stamp) = try await Task.detached(priority:.userInitiated) {
                    let rex = Rex(host)
                    var dest: Rex.Destination
                    if let session {
                        dest = .init(session:session.id,window:tab?.id)
                    } else if let project {
                        dest = try rex.resolve(project, in:list, launch:launch, resumeID:resumeID)
                    } else { throw Problem(L("未指定会话")) }
                    let snapshot = try rex.snapshot()
                    if dest.window == nil, let saved = previous[host + "|" + dest.session],
                       snapshot.sessions?.first(where: { $0.id == dest.session })?.tabs?.contains(where: { $0.id == saved }) == true {
                        dest.window = saved
                    }
                    let (s,t,block) = try snapshot.terminal(dest)
                    let socket = snapshot.endpoint
                    guard let socket, socket.hasPrefix("/"), !socket.contains(":") else { throw Problem(L("无法定位 Rex Server 的 Unix 套接字")) }
                    return (snapshot, Selection(host:host,session:s.id,tab:t.id,block:block,socket:socket),t.stamp)
                }.value
                guard allHosts.contains(host) else { return }
                refreshVersion[host,default:0] += 1
                snapshots[host] = snapshot
                display(selection,stamp:stamp)
            } catch { notice = error.localizedDescription }
        }
    }

    func closeFromSidebar(_ host:String,session:Session,tab:Tab) {
        guard let snapshot = snapshots[host], let socket = snapshot.endpoint,
              let latest = snapshot.sessions?.first(where:{ $0.id == session.id }),
              let target = latest.tabs?.first(where:{ $0.id == tab.id }), let block = target.block else { return }
        let selection = Selection(host:host,session:latest.id,tab:target.id,block:block,socket:socket)
        closeTab(selection,latest,target)
    }

    func closeTab(_ current: Selection, _ session: Session, _ tab: Tab, block:String? = nil) {
        guard !busy else { return }
        // The data stream ends before the close RPC returns. Keep the last frame
        // on screen while that specific pane/window is being closed.
        closing = CloseTarget(host:current.host,tab:tab.id,block:block)
        refreshVersion[current.host,default:0] += 1
        busy = true
        Task {
            defer {
                busy = false
                closing = nil
                refresh(full:false)
            }
            do {
                let rex = Rex(current.host)
                let jobs = try await Task.detached { try rex.close(session:session.id,tab:tab.id,block:block) }.value
                if !jobs.isEmpty {
                    let label = block == nil ? L("标签") : L("分屏")
                    let alert = NSAlert()
                    let title = tab.displayTitle == "Terminal" && jobs.count == 1 ? jobs[0] : tab.displayTitle
                    alert.messageText = block == nil ? L("关闭「%@」标签？", title) : L("关闭当前分屏？")
                    alert.informativeText = L("关闭%@会结束正在运行的 %@。", label, jobs.joined(separator: L("、")))
                    alert.addButton(withTitle:L("取消"))
                    alert.addButton(withTitle:L("结束并关闭"))
                    guard alert.runModal() == .alertSecondButtonReturn else { return }
                    _ = try await Task.detached {
                        try rex.close(session:session.id,tab:tab.id,block:block,confirmed:true)
                    }.value
                }
                if block != nil {
                    let next = try await Task.detached { try rex.snapshot() }.value
                    snapshots[current.host] = next
                    let (_,_,focused) = try next.terminal(.init(session:session.id,window:tab.id))
                    if selected == current { zoomedBlock = nil; selected = current.withBlock(focused) }
                } else {
                    snapshots[current.host]?.removeTab(tab.id,session:session.id)
                    retained.removeAll { $0.host == current.host && $0.tab == tab.id }
                    if selected?.host == current.host && selected?.tab == tab.id {
                        let tabs = session.tabs ?? []
                        let index = tabs.firstIndex(where:{ $0.id == tab.id }) ?? 0
                        let rest = tabs.filter { $0.id != tab.id }
                        if rest.isEmpty { selected = nil }
                        else { _ = openKnown(current.host,session,rest[min(index,rest.count-1)]) }
                    }
                }
            } catch { notice = error.localizedDescription }
        }
    }

    func add() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = L("添加项目")
        if panel.runModal() == .OK {
            change { list in panel.urls.forEach { list.add($0) } }
            scan()
        }
    }
    func newTree(_ p:Project) {
        guard !busy else { return }
        let dialog = NSAlert()
        dialog.messageText = L("从当前 HEAD 创建 Worktree")
        dialog.informativeText = p.path + L("\n输入新分支名，下一步选择新目录。")
        let field = NSTextField(frame:NSRect(x:0,y:0,width:270,height:24))
        field.placeholderString = "feat/example"
        dialog.accessoryView = field
        dialog.window.initialFirstResponder = field
        dialog.addButton(withTitle:L("下一步"))
        dialog.addButton(withTitle:L("取消"))
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        let branch = field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !branch.isEmpty else { return }
        let panel = NSSavePanel()
        panel.directoryURL = URL(fileURLWithPath:p.path).deletingLastPathComponent()
        panel.nameFieldStringValue = p.name + "-" + branch.replacingOccurrences(of:"/",with:"-")
        panel.prompt = L("创建")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await Task.detached { try Catalog.createTree(from:p,branch:branch,in:url) }.value
                change { _ = $0.hidden.remove(url.path) }
                if collapsed.contains("|" + p.path) { fold("|" + p.path) }
                scan()
            } catch { notice = error.localizedDescription }
        }
    }
    func renameTab(_ host:String,_ session:Session,_ tab:Tab) {
        let dialog = NSAlert()
        dialog.messageText = L("标签标题")
        let field = NSTextField(string:tab.displayTitle)
        field.frame.size = NSSize(width:310,height:24)
        dialog.accessoryView = field
        dialog.addButton(withTitle:L("保存"))
        dialog.addButton(withTitle:L("取消"))
        dialog.addButton(withTitle:L("恢复自动标题"))
        dialog.window.initialFirstResponder = field
        let answer = dialog.runModal()
        guard answer == .alertFirstButtonReturn || answer == .alertThirdButtonReturn else { return }
        let text = field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        let label = answer == .alertThirdButtonReturn ? (tab.agent ?? "Terminal") : String(text.prefix(100))
        guard !label.isEmpty else { return }
        Task {
            do {
                _ = try await Task.detached {
                    try Rex(host).run(["window","rename","-s",session.id,"--",tab.id,label])
                }.value
                refreshHost(host,full:false)
            } catch { notice = error.localizedDescription }
        }
    }
    func rename(_ p: Project) {
        let dialog = NSAlert()
        dialog.messageText = L("项目显示名称")
        let field = NSTextField(string: p.name)
        field.frame.size = NSSize(width: 260, height: 24)
        dialog.accessoryView = field
        dialog.addButton(withTitle: L("保存"))
        dialog.addButton(withTitle: L("取消"))
        dialog.window.initialFirstResponder = field
        if dialog.runModal() == .alertFirstButtonReturn {
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { change { list in
                if let i = list.projects.firstIndex(of: p) { list.projects[i].name = name }
            } }
        }
    }
}
