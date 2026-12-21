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
    private var hostLayout = HostLayout()
    private var updating = Set<String>()
    private var pendingRefresh = [String:Bool]()
    private var agentUpdates = [String:Task<Void,Never>]()
    private var scanning = false
    private var writable = false
    struct Selection: Hashable {
        let host, session, tab, block, socket: String
    }
    private static let paneKey = "workspaceSelectedPane"
    private var pendingPane = UserDefaults.standard.data(forKey:Model.paneKey).flatMap {
        try? JSONDecoder().decode(SavedPane.self,from:$0)
    }
    private(set) var restoredSelection:Selection?
    @Published private(set) var retained: [Selection] = []
    @Published var selected: Selection? {
        didSet {
            // Explicit navigation (including Home) wins over a late host snapshot.
            pendingPane = nil
            restoredSelection = nil
            guard let s = selected else {
                UserDefaults.standard.removeObject(forKey:Self.paneKey)
                retained.removeAll()
                return
            }
            let pane = SavedPane(host:s.host,session:s.session,tab:s.tab,block:s.block)
            UserDefaults.standard.set(try? JSONEncoder().encode(pane),forKey:Self.paneKey)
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
    // The new terminal is visible before Pi has loaded its extensions.
    @Published private var startingPi = [String:Selection]()
    @Published private(set) var deletingHistory = Set<UUID>()
    private var indexing: Task<Void,Never>?

    @Published private(set) var remoteHistory = [String:RemoteHistory]()
    private var remoteReaders = [String:Task<Void,Never>]()
    private func loadRemoteHistory(_ host:String) {
        guard !host.isEmpty, connected.contains(host), snapshots[host] != nil,
              remotes[host] != nil, remoteReaders[host] == nil else { return }
        remoteReaders[host] = Task {
            defer { if !Task.isCancelled { remoteReaders[host] = nil } }
            do {
                let result = try await Task.detached(priority:.utility) { try RemoteHistory.read(Rex(host)) }.value
                guard !Task.isCancelled, connected.contains(host) else { return }
                if result != remoteHistory[host] { remoteHistory[host] = result }
            } catch {
                if !Task.isCancelled && remoteHistory[host] == nil {
                    notice = L("未能读取 %@ 的历史会话，可按 ⌘R 重试。",host)
                }
            }
        }
    }

    func historyRows(live:[AgentEntry],query:String) -> [AgentHistory] {
        // A missing snapshot during reconnect is not evidence that the
        // conversations on that host have ended.
        var rows = [AgentHistory]()
        if let local = snapshots[""], local.incomplete != true {
            rows = AgentHistory.rows(history,projects:catalog.projects,live:live,query:query)
        }
        for host in connected where snapshots[host] != nil && snapshots[host]?.incomplete != true {
            guard let saved = remoteHistory[host], let remote = remotes[host] else { continue }
            rows += AgentHistory.rows(saved.sessions,projects:remote.projects,live:live,query:query,host:host)
        }
        return rows.filter { startingPi[$0.rowKey] == nil }.sorted { $0.session.updated > $1.session.updated }
    }

    func refreshHistory() {
        for host in connected { loadRemoteHistory(host) }
        indexing?.cancel()
        let paths = Set(catalog.projects.map(\.path))
        indexing = Task {
            for delay in [0,1,3] {
                if delay > 0 { try? await Task.sleep(for:.seconds(delay)) }
                guard !Task.isCancelled else { return }
                let reader = Task.detached(priority:.utility) { [history] in
                    SavedSession.load(paths:paths,previous:history)
                }
                let result = await withTaskCancellationHandler(operation: { await reader.value }, onCancel: { reader.cancel() })
                guard !Task.isCancelled else { return }
                if result.sessions != history { history = result.sessions }
                if !result.retryCodex { return }
            }
        }
    }

    func deleteHistory(_ items:[SavedSession]) {
        guard !items.isEmpty, !busy, deletingHistory.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        let bases = items.filter(\.isCodexBase).count
        if items.count == 1 {
            alert.messageText = bases == 1 ? L("归档「%@」？",items[0].title) : L("删除「%@」？",items[0].title)
        } else {
            alert.messageText = bases > 0 ? L("归档 %d 条，删除 %d 条？",bases,items.count - bases) : L("删除 %d 条历史会话？",items.count)
        }
        var details = [String]()
        if items.count == 1 {
            details.append(items[0].historyAgent + " · " + (items[0].path as NSString).abbreviatingWithTildeInPath)
        }
        if bases > 0 {
            details.append(L("Fork 仍引用原会话的记录。归档后原会话会从历史列表移除，Fork 仍可继续使用。"))
        }
        if items.contains(where:{ $0.agent == "Codex" && !$0.isCodexBase }) {
            details.append(L("Codex 会永久删除原始对话，无法撤销。"))
        }
        if items.contains(where:{ $0.agent != "Codex" }) {
            details.append(L("Claude 和 Pi 的原始对话文件将移到废纸篓。"))
        }
        alert.informativeText = details.joined(separator:"\n")
        alert.addButton(withTitle:L("取消"))
        alert.addButton(withTitle:SavedSession.removalTitle(items)).hasDestructiveAction = bases != items.count
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        deletingHistory = Set(items.map(\.id))
        notice = ""
        indexing?.cancel()
        let projects = catalog.projects
        Task {
            defer { deletingHistory.removeAll(); refreshHistory() }
            do {
                let removed = try await Task.detached(priority:.userInitiated) {
                    let snapshot = try Rex().snapshot()
                    guard snapshot.incomplete != true else { throw Problem(L("无法确认会话状态，未删除。请刷新后重试。")) }
                    let latest = SavedSession.read(paths:Set(projects.map(\.path)))
                    let live = AgentEntry.entries(host:"",projects:projects,snapshot:snapshot,read:[:])
                    let rows = AgentHistory.rows(latest,projects:projects,live:live,query:"")
                    let allowed = Dictionary(uniqueKeysWithValues:rows.map { ($0.id,$0.session) })
                    var deleted = Set<UUID>()
                    for item in items where allowed[item.id] == item {
                        do {
                            if item.isCodexBase { try item.archiveBase() }
                            else { try item.deleteOriginal() }
                            deleted.insert(item.id)
                        }
                        catch { continue }
                    }
                    return deleted
                }.value
                history.removeAll { removed.contains($0.id) }
                if removed.count < items.count {
                    notice = L("%d 条会话未处理。请检查会话是否仍在使用、文件权限及客户端版本。",items.count - removed.count)
                }
            } catch { notice = L("无法确认会话状态，未删除。请刷新后重试。") }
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
        for host in allHosts where agentStreams[host] == nil && (host.isEmpty || !waitingForNetwork) {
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

    private func restorePane(_ host:String,from snapshot:Snapshot) {
        guard let pane = pendingPane, pane.host == host, !busy, pendingNotification == nil,
              snapshot.incomplete != true, let socket = snapshot.endpoint,
              socket.hasPrefix("/"), !socket.contains(":") else { return }
        guard let block = pane.resolvedBlock(in:snapshot) else {
            selected = nil
            return
        }
        // Reattach without launching a command, changing server focus or marking
        // work completed while the app was away as read.
        var target = Selection(host:host,session:pane.session,tab:pane.tab,block:block,socket:socket)
        if snapshot.sessions?.first(where: { $0.id == pane.session })?.tabs?
            .first(where: { $0.id == pane.tab })?.codexWaitingForWriter?[block] == true {
            let entries = AgentEntry.entries(host:host,projects:[],snapshot:snapshot,read:[:])
            if let locked = entries.first(where: { $0.tab.id == pane.tab && $0.block == block }),
               let writer = locked.writerCandidate(in:entries) {
                target = Selection(host:host,session:writer.session.id,tab:writer.tab.id,block:writer.block,socket:socket)
            }
        }
        selected = target
        restoredSelection = target
        lastTab[host + "|" + pane.session] = target.tab
    }

    private func refreshHost(_ host:String,full:Bool) {
        guard allHosts.contains(host), closing?.host != host, host.isEmpty || !waitingForNetwork else { return }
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
                let projects = host.isEmpty ? catalog.projects : nil
                let snapshot = try await Task.detached(priority:.utility) { try rex.snapshot(syncTitlesFor:projects) }.value
                guard allHosts.contains(host), version == refreshVersion[host,default:0] else { return }
                if snapshots[host] != snapshot {
                    let previous = snapshots[host]
                    snapshots[host] = snapshot
                    if !host.isEmpty, remoteHistory[host] != nil,
                       previous?.agentProcesses != snapshot.agentProcesses { loadRemoteHistory(host) }
                }
                if let pending = pendingNotification, pending.host == host, !busy, snapshot.incomplete != true {
                    pendingNotification = nil
                    if let entry = agentList.entries.first(where:{
                        $0.host == host && $0.group == .blocked && $0.notificationID(snapshot.instance) == pending.id
                    }) { openAgent(entry) }
                }
                restorePane(host,from:snapshot)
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
                if host.isEmpty { finishNetworkStartup() }
                snapshots[host] = nil
                if pendingNotification?.host == host { pendingNotification = nil }
                errors[host] = error.localizedDescription
            }
        }
    }

    // Initial discovery is visible. Periodic refreshes should keep the last settled status.
    @Published private var catalogUnavailable = Set<String>()
    func isConnecting(_ host:String) -> Bool {
        !host.isEmpty && connected.contains(host) && errors[host] == nil &&
            (snapshots[host] == nil || (remotes[host] == nil && !catalogUnavailable.contains(host)))
    }

    func reconnect(_ host:String) {
        guard !host.isEmpty else { refresh(full:true); return }
        errors[host] = nil
        catalogUnavailable.remove(host)
        refreshHost(host,full:true)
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
                guard connected.contains(host) else { return }
                if let catalog {
                    if remotes[host] != catalog { remotes[host] = catalog }
                    if remoteHistory[host] == nil { loadRemoteHistory(host) }
                    if catalogUnavailable.contains(host) { catalogUnavailable.remove(host) }
                } else if remotes[host] == nil && !catalogUnavailable.contains(host) {
                    catalogUnavailable.insert(host)
                }
            }
        }
    }

    private var checkingNetwork = false
    private var waitingForNetwork = UserDefaults.standard.bool(forKey:"tailEnabled") && TailnetClient.available
    private var nextNetworkCheck = Date.distantPast
    private var lastInstance:String?
    private var networkWasReady = false

    private func finishNetworkStartup() {
        guard waitingForNetwork else { return }
        waitingForNetwork = false
        monitorAgents()
        for host in connected { refreshHost(host,full:true) }
    }

    private func restoreNetwork(_ snap:Snapshot) {
        let settings = UserDefaults.standard
        guard let id = snap.instance, settings.bool(forKey:"tailEnabled"),
              let name = settings.string(forKey:"tailName"), NetworkNode.validName(name) else {
            finishNetworkStartup()
            return
        }
        guard !checkingNetwork, id != lastInstance || Date() >= nextNetworkCheck else { return }
        let first = id != lastInstance
        lastInstance = id
        checkingNetwork = true
        Task {
            defer { checkingNetwork = false }
            do {
                let node = try await Task.detached(priority:.utility) {
                    let rex = Rex()
                    if first { _ = try? rex.hosts() }
                    if !first {
                        let current = try rex.network()
                        if current.state != "disabled" { return current }
                    }
                    return try rex.network(["on","--hostname",name])
                }.value
                nextNetworkCheck = Date().addingTimeInterval(node.state == "running" ? 30 : 3)
                if waitingForNetwork {
                    // A freshly launched helper may need a few seconds to join.
                    if node.state != "starting" || !first { finishNetworkStartup() }
                } else if node.proxy != nil && !networkWasReady {
                    for host in connected where snapshots[host] == nil { reconnect(host) }
                }
                networkWasReady = node.proxy != nil
            } catch {
                finishNetworkStartup()
                nextNetworkCheck = Date().addingTimeInterval(30)
                notice = L("Tailscale 未恢复，请从主机菜单检查连接。")
            }
        }
    }

    func changeHost(_ original:String,to name:String?,address:String? = nil) async throws {
        guard !busy else { throw Problem(L("请稍后重试")) }
        let args = try Rex.hostChange(original,to:name,address:address)
        busy = true
        defer { busy = false }
        let labels = try await Task.detached(priority:.userInitiated) {
            let cli = Rex()
            try cli.run(args)
            return try? cli.hosts()
        }.value
        let wasConnected = connected.contains(original)
        let current = selected
        if wasConnected { toggleHost(original) }
        hostLayout.replace(original,with:address == nil ? name : nil)
        hosts = labels ?? (hosts.filter { $0 != original } + [name].compactMap { $0 })
        let folded = collapsed.filter { $0 == original || $0.hasPrefix(original + "|") }
        collapsed.subtract(folded)
        if let name, address == nil {
            collapsed.formUnion(folded.map { name + $0.dropFirst(original.count) })
            if let current, current.host == original {
                pendingPane = SavedPane(host:name,session:current.session,tab:current.tab,block:current.block)
            }
        }
        UserDefaults.standard.set(Array(collapsed),forKey:"collapsed")
        if let name, wasConnected, !connected.contains(name) { toggleHost(name) }
    }

    func removeHost(_ label:String) {
        let alert = NSAlert()
        alert.messageText = L("删除主机「%@」？",label)
        alert.informativeText = L("会从主机列表移除连接配置，并随 Rex Home 同步。远端项目、终端和历史会话都会保留。")
        alert.addButton(withTitle:L("删除主机")).hasDestructiveAction = true
        alert.addButton(withTitle:L("取消")).keyEquivalent = "\u{1b}"
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task {
            do { try await changeHost(label,to:nil) }
            catch { notice = error.localizedDescription }
        }
    }

    func toggleHost(_ host: String) {
        guard !host.isEmpty else { return }
        let first = hostLayout.remember(host)
        if first && !connected.contains(host) {
            collapsed.insert(host)
            UserDefaults.standard.set(Array(collapsed),forKey:"collapsed")
        }
        errors[host] = nil
        catalogUnavailable.remove(host)
        if !connected.insert(host).inserted {
            connected.remove(host)
            refreshVersion[host,default:0] += 1
            agentUpdates.removeValue(forKey:host)?.cancel()
            pendingRefresh[host] = nil
            retained.removeAll { $0.host == host }
            if selected?.host == host || pendingPane?.host == host { selected = nil }
            snapshots[host] = nil
            remotes[host] = nil
            remoteReaders.removeValue(forKey:host)?.cancel()
            remoteHistory[host] = nil
        }
        hostLayout.persist()
        UserDefaults.standard.set(Array(connected), forKey: "connected")
        monitorAgents()
        refresh(full: true)
    }
    func foldHosts(except host:String? = nil) {
        collapsed = HostLayout.folding(allHosts,except:host,into:collapsed)
        UserDefaults.standard.set(Array(collapsed),forKey:"collapsed")
    }

    func expandHosts() {
        collapsed.subtract(allHosts)
        UserDefaults.standard.set(Array(collapsed), forKey: "collapsed")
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
        if host.isEmpty, let resumeID, deletingHistory.contains(resumeID) { return }
        let list = host.isEmpty ? catalog : remotes[host] ?? Catalog()
        notice = ""
        if launch == nil {
            if let session, openKnown(host,session,tab) { return }
            if let project, let matches = snapshots[host]?.sessions?.filter({ $0.label.hasSuffix(project.suffix) }),
               matches.count == 1, openKnown(host,matches[0],nil) { return }
        }
        let remoteIndex = remoteHistory[host]
        let piKey = launch == .pi ? resumeID.map { host + "|" + $0.uuidString } : nil
        if let piKey, let target = startingPi[piKey],
           let tab = snapshots[host]?.sessions?.first(where:{ $0.id == target.session })?.tabs?.first(where:{ $0.id == target.tab }) {
            display(target,stamp:tab.stamp,focusBlock:true)
            return
        }
        let saved = piKey == nil ? [] : (host.isEmpty ? history : remoteIndex?.sessions ?? [])
        let previous = lastTab
        busy = true
        notice = ""
        Task {
            defer { busy = false }
            do {
                let (snapshot,selection,stamp,created) = try await Task.detached(priority:.userInitiated) {
                    let rex = Rex(host)
                    if let launch, [.resume,.codexResume,.pi].contains(launch), let resumeID {
                        let agent = launch == .pi ? "Pi" : launch == .resume ? "Claude" : "Codex"
                        var latest = try rex.snapshot()
                        guard latest.incomplete != true else { throw Problem(L("未指定会话")) }
                        guard let socket = latest.endpoint, socket.hasPrefix("/"), !socket.contains(":") else {
                            throw Problem(L("无法定位 Rex Server 的 Unix 套接字"))
                        }
                        // A writer can appear after the history list was loaded.
                        if !host.isEmpty, latest.agentProcesses.keys.contains(where: { $0.hasPrefix(agent + "|") }) {
                            try RemoteHistory.read(rex, liveOnly:true).identify(&latest)
                        } else {
                            remoteIndex?.identify(&latest)
                        }
                        let live = AgentList(entries:AgentEntry.entries(host:host,projects:list.projects,snapshot:latest,read:[:]))
                        if let entry = live.resumeTarget(host:host,agent:agent,id:resumeID,history:saved) {
                            return (latest,Selection(host:host,session:entry.session.id,tab:entry.tab.id,
                                                     block:entry.block,socket:socket),entry.tab.stamp,false)
                        }
                    }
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
                    return (snapshot, Selection(host:host,session:s.id,tab:t.id,block:block,socket:socket),t.stamp,true)
                }.value
                guard allHosts.contains(host) else { return }
                refreshVersion[host,default:0] += 1
                if created, let piKey {
                    startingPi[piKey] = selection
                    Task {
                        try? await Task.sleep(for:.seconds(10))
                        if startingPi[piKey] == selection { startingPi[piKey] = nil }
                    }
                }
                snapshots[host] = snapshot
                display(selection,stamp:stamp,focusBlock:resumeID != nil)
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
                let completions = tab.readCompletions(read)
                let jobs = try await Task.detached {
                    try rex.close(session:session.id,tab:tab.id,block:block,readCompletions:completions)
                }.value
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
