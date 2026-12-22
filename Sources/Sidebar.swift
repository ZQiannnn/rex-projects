import SwiftUI

private struct Line: View {
    @AppStorage("projectSize") private var fontSize = 12
    var icon: String
    var title: String
    var color: Color
    var small = false
    var detail: String? = nil
    var subtitle: String? = nil
    var isProject = false
    var isHome = false
    var agent: AgentMark? = nil
    var loading = false
    var inset: CGFloat = 0
    var close: (() -> Void)? = nil
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isProject { ProjectMark(name:title,tint:color,isHome:isHome,size:20) }
                else if let agent { AgentIcon(mark:agent,size:14).frame(width:17) }
                else { Image(systemName: icon).font(.system(size:12)).foregroundStyle(color).frame(width: 17) }
                VStack(alignment:.leading,spacing:1) {
                    Group {
                        if agent != nil { AgentTitle(title:title,loading:loading) }
                        else { Text(title) }
                    }.font(.system(size:CGFloat(fontSize) - (small ? 0.5 : 0), weight: isProject ? .medium : .regular))
                        .foregroundStyle(.primary.opacity(small ? 0.79 : 0.92))
                        .lineLimit(1).truncationMode(.middle)
                    if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                }
                Spacer(minLength: 1)
                if hover && close != nil { Color.clear.frame(width:19,height:1) }
                else if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            .padding(.leading, 5 + inset).padding(.trailing, 5)
            .frame(height: subtitle != nil ? 37 : small ? 25 : 29)
            .background(.primary.opacity(hover ? 0.09 : 0),in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .overlay(alignment:.trailing) {
            if hover, let close {
                Button(action:close) {
                    Image(systemName:"xmark").font(.system(size:10,weight:.semibold))
                        .frame(width:23,height:23).contentShape(Rectangle())
                }.buttonStyle(.plain).help(L("关闭标签")).accessibilityLabel(L("关闭标签"))
            }
        }
        .onHover { hover = $0 }
    }
}

private struct HostAnchor: Hashable { let host: String }

// Keep the tree eager so that offscreen terminal IDs remain reachable from the Agent list.
// Only the header moves, clamped to its own section so the next host pushes it away.
private struct HostSection<Header: View, Rows: View>: View {
    @ViewBuilder let header: () -> Header
    @ViewBuilder let rows: () -> Rows
    private let height: CGFloat = 34

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: height)
            rows()
        }
        .overlay {
            GeometryReader { proxy in
                let top = proxy.frame(in: .scrollView).minY
                header().frame(height: height).background(Ink.rail)
                    .offset(y: min(max(0, -top), max(0, proxy.size.height - height)))
            }
        }
    }
}

struct Sidebar: View {
    @ObservedObject var m: Model
    @AppStorage("showOnlyActiveProjects") private var activeOnly = false
    @AppStorage("showProjectWorktrees") private var showWorktrees = true
    @AppStorage("agentsView") private var agentsView = false
    @State private var query = ""
    @State private var agentQuery = ""
    @State private var locatedTab: String?
    @State private var hostSelection: String?
    @State private var revealedWorktree: (host:String, path:String)?
    @State private var sectionHeights: [String: CGFloat] = [:]
    @State private var network = false
    @State private var editingHost:Rex.SavedHost?
    @State private var hovered: String?
    @FocusState private var searching: Bool
    @State private var dropTarget = false
    var body: some View {
        let list = m.agentList
        let matches = list.matching(agentQuery)
        let history = agentsView ? m.historyRows(live:list.entries,query:agentQuery) : []
        let search = agentsView ? $agentQuery : $query
        VStack(spacing: 0) {
            HStack {
                Color.clear.frame(width:70,height:1)
                Spacer()
                if m.busy && m.closing == nil { ProgressView().controlSize(.small) }
                Button { m.selected = nil } label: { Image(systemName:"square.grid.2x2") }.help(L("工作区首页") + "   ⇧⌘H")
                Button { m.refresh(full:true); m.refreshHistory() } label: { Image(systemName:"arrow.clockwise") }
                    .help(L("刷新项目和会话")).keyboardShortcut("r")
                Button { m.add() } label: { AddProjectIcon() }
                    .accessibilityLabel(L("添加本机项目")).help(L("添加本机项目")).keyboardShortcut("o")
            }.buttonStyle(.plain).foregroundStyle(.secondary).padding(.horizontal,13).frame(height:33)
            SidebarSwitcher(agents:$agentsView,list:list)
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField(agentsView ? L("搜索 Agent 或会话") : L("搜索项目或会话"),text:search).textFieldStyle(.plain).focused($searching)
                    .onChange(of:searching) { _,active in if active && !agentsView { m.refreshHistory() } }
                    .onSubmit {
                        if agentsView {
                            if let entry = matches.first { m.openAgent(entry); searching = false }
                            else if let row = history.first {
                                m.open(row.host,project:row.project,launch:row.session.launch,resumeID:row.id)
                                searching = false
                            }
                        } else if let group = m.results(for:query).first {
                            group.openFirst(m)
                            searching = false
                            query = ""
                        }
                    }
                if search.wrappedValue.isEmpty {
                    Button("⌘P") { globalSearch() }.buttonStyle(.plain)
                        .font(.caption).foregroundStyle(.secondary).help(L("搜索项目或会话"))
                } else {
                    Button { search.wrappedValue = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain)
                }
            }.padding(.horizontal,8).frame(height:26).background(.white.opacity(0.07),in: RoundedRectangle(cornerRadius:7)).padding(.horizontal,10).frame(height:33)
            if !m.notice.isEmpty {
                HStack(alignment:.top) {
                    Text(m.notice).font(.callout).textSelection(.enabled)
                    Spacer()
                    Button { m.notice = "" } label: { Image(systemName:"xmark") }.buttonStyle(.plain)
                }.padding(10).background(.orange.opacity(0.12))
            }
            GeometryReader { area in
                VStack(spacing:0) {
                    ZStack {
                        projectTree
                            .opacity(agentsView ? 0 : 1).allowsHitTesting(!agentsView).accessibilityHidden(agentsView)
                        AgentBrowser(m:m,entries:matches,history:history,filtering:!agentQuery.isEmpty,visible:agentsView,reveal:reveal)
                            .opacity(agentsView ? 1 : 0).allowsHitTesting(agentsView).accessibilityHidden(!agentsView)
                    }
                    .overlay {
                        if dropTarget {
                            RoundedRectangle(cornerRadius:10)
                                .fill(Ink.mint.opacity(0.08))
                                .strokeBorder(Ink.mint,style:StrokeStyle(lineWidth:1.5,dash:[5,4]))
                                .padding(6).allowsHitTesting(false)
                        }
                    }
                    .dropDestination(for:URL.self) { urls,_ in
                        let dirs = urls.filter { $0.isFileURL && (try? $0.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true }
                        m.change { c in dirs.forEach { c.add($0) } }
                        if !dirs.isEmpty { agentsView = false; query = ""; m.scan() }
                        return !dirs.isEmpty
                    } isTargeted: { dropTarget = $0 }
                    if !agentsView {
                        Agents(m:m,availableHeight:area.size.height,entries:list.entries)
                    }
                }
            }
            Divider()
            HStack(spacing:8) {
                Text(localizedCount(m.catalog.projects.filter { $0.parent == nil }.count, "%d 项目", singular: "1 project") + " · " + localizedCount(m.catalog.projects.filter { $0.parent != nil }.count, "%d 分支", singular: "1 branch"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button(L("Tailscale 与手机配对…")) { network = true }
                    Divider()
                    ForEach(Set(m.hosts).union(m.connected).sorted(),id:\.self) { host in
                        Button { m.toggleHost(host) } label: {
                            Label(host, systemImage:m.connected.contains(host) ? "checkmark.circle.fill" : "circle")
                        }
                    }
                    if !m.hosts.isEmpty {
                        Menu(L("管理主机")) {
                            ForEach(m.hosts,id:\.self) { host in
                                Menu(host) { hostActions(host) }
                            }
                        }
                    }
                    Button(L("添加远程 Mac…")) { network = true }
                } label: { Label(L("主机"),systemImage:"network") }.menuStyle(.borderlessButton).fixedSize()
            }.padding(.horizontal,15).frame(height:32)
        }
        .frame(minWidth:246,idealWidth:308,maxWidth:420,minHeight:380,idealHeight:690)
        .background(Ink.rail)
        .task(id:agentsView ? m.catalog.projects.map(\.path) : nil) {
            if agentsView { m.refreshHistory() }
        }
        .onChange(of:list.entries.map(\.id).sorted()) { old,new in
            if agentsView && !Set(old).isSubset(of:Set(new)) { m.refreshHistory() }
        }
        .onChange(of:m.sidebarSearchRequest) { _,_ in globalSearch() }
        .sheet(item:$editingHost) { HostEditor(m:m,original:$0) }
        .sheet(isPresented:$network) { NetworkSettings(m:m) }
        .task {
            var tick = 0
            while !Task.isCancelled {
                m.refresh(full: tick % 10 == 0)
                tick += 1
                try? await Task.sleep(for:.seconds(4))
            }
        }
    }

    private func globalSearch() {
        if m.selected == nil { m.searchRequest += 1; return }
        agentsView = false
        m.refreshHistory()
        searching = true
    }

    private func reveal(_ entry:AgentEntry) {
        query = ""
        revealedWorktree = nil
        hostSelection = m.allHosts.count > 1 ? entry.host : nil
        var keys = [entry.host]
        if let project = entry.project {
            keys.append(entry.host + "|" + project.path)
            if let parent = project.parent {
                if !showWorktrees { revealedWorktree = (entry.host, project.path) }
                keys.append(entry.host + "|" + parent)
            }
        }
        for key in keys where m.collapsed.contains(key) { m.fold(key) }
        agentsView = false
        locatedTab = entry.host + "|" + entry.tab.id
    }

    @ViewBuilder private var searchResults: some View {
        let groups = m.results(for:query)
        if groups.isEmpty { Text(L("没有匹配的项目或会话")).font(.callout).foregroundStyle(.secondary).padding(10) }
        ForEach(groups) { group in
            Line(icon:"folder",title:group.project.name,color:Ink.accent(group.project,in:m.catalog.projects),
                 subtitle:group.host.isEmpty ? (group.project.path as NSString).abbreviatingWithTildeInPath : group.host,
                 isProject:true,isHome:group.project.usesHomeIcon(local:group.host.isEmpty)) {
                m.open(group.host,project:group.project)
            }
            SessionRows(m:m,group:group,showHistory:true,compact:true)
        }
    }

    private var projectTree: some View {
        let hosts = m.allHosts
        return ScrollViewReader { reader in
            VStack(spacing: 0) {
                if hosts.count > 1 && query.isEmpty {
                    HostNavigation(hosts: hosts, selection: hostSelection,
                                   online: Set(m.snapshots.keys).subtracting(m.errors.keys),
                                   activeOnly: $activeOnly, showWorktrees: $showWorktrees) { host in
                        searching = false
                        hostSelection = host
                        if let host, m.collapsed.contains(host) { m.fold(host) }
                        Task { @MainActor in
                            await Task.yield()
                            withAnimation(.easeOut(duration: 0.16)) {
                                reader.scrollTo(HostAnchor(host: host ?? ""), anchor: .top)
                            }
                        }
                    }
                }
                GeometryReader { area in
                    ScrollView {
                        if query.isEmpty {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(hosts, id: \.self) { host in
                                    section(host)
                                        .id(HostAnchor(host: host))
                                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                                            sectionHeights[host] = $0
                                        }
                                }
                                // Supply just enough room to align a short final group with the top.
                                if let target = hostSelection, !target.isEmpty, shown(target) {
                                    let tail = hosts.drop { $0 != target }.reduce(CGFloat(0)) { $0 + (sectionHeights[$1] ?? 0) }
                                    Color.clear.frame(height: max(0, area.size.height - tail))
                                }
                            }
                        } else {
                            LazyVStack(alignment: .leading, spacing: 1) { searchResults }.padding(8)
                        }
                    }
                }
            }
            .onChange(of: hosts) { _, updated in
                if let hostSelection, !updated.contains(hostSelection) { self.hostSelection = nil }
                sectionHeights = sectionHeights.filter { updated.contains($0.key) }
                if updated.count < 2 { hostSelection = nil }
                if let revealedWorktree, !updated.contains(revealedWorktree.host) { self.revealedWorktree = nil }
            }
            .onChange(of: agentsView) { _, active in if active { revealedWorktree = nil } }
            .onChange(of: showWorktrees) { _,_ in revealedWorktree = nil }
            .onChange(of: activeOnly) { _,_ in
                revealedWorktree = nil
                guard locatedTab == nil else { return }
                hostSelection = nil
                reader.scrollTo(HostAnchor(host: ""), anchor: .top)
            }
            .task(id:m.restoredSelection) {
                guard !agentsView, let pane = m.restoredSelection else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                reader.scrollTo(pane.host + "|" + pane.tab)
            }
            .task(id:locatedTab) {
                guard let id = locatedTab else { return }
                await Task.yield()
                reader.scrollTo(id,anchor:.center)
                try? await Task.sleep(for:.milliseconds(1500))
                if !Task.isCancelled { locatedTab = nil }
            }
        }
    }

    func shown(_ key:String) -> Bool { !m.collapsed.contains(key) }
    func disclosure(_ key:String, enabled:Bool) -> some View {
        Button { m.fold(key) } label: {
            Image(systemName: shown(key) ? "chevron.down" : "chevron.right")
                .font(.system(size:9,weight:.medium)).foregroundStyle(.secondary)
                .frame(width:16,height:24).contentShape(Rectangle())
        }.buttonStyle(.plain).opacity(enabled ? 1 : 0).disabled(!enabled)
    }
    @ViewBuilder private func hostActions(_ host:String) -> some View {
        Button(L("编辑主机…")) {
            Task {
                do {
                    let saved = try await Task.detached { try Rex().savedHosts() }.value
                    guard let item = saved.first(where:{ $0.label == host }) else { throw Problem(L("找不到主机")) }
                    editingHost = item
                } catch { m.notice = error.localizedDescription }
            }
        }.disabled(m.busy)
        if m.connected.contains(host) {
            if m.errors[host] != nil { Button(L("重新连接")) { m.reconnect(host) } }
            Button(L("断开连接")) { m.toggleHost(host) }.disabled(m.busy)
        } else {
            Button(L("连接主机")) { m.toggleHost(host) }.disabled(m.busy)
        }
        Divider()
        Button(L("删除主机…"),role:.destructive) { m.removeHost(host) }.disabled(m.busy)
    }

    @ViewBuilder private func hostMenu(_ host: String) -> some View {
        if host.isEmpty {
            Button { m.add() } label: { Label(L("添加项目"),systemImage:"folder.badge.plus") }
            Divider()
        }
        if !m.connected.isEmpty {
            Button(L("只展开此主机")) { hostSelection = host; m.foldHosts(except: host) }
            Button(L("展开所有主机")) { m.expandHosts() }
            Button(L("收起所有主机")) { hostSelection = nil; m.foldHosts() }
            Divider()
        }
        if !host.isEmpty { hostActions(host) }
        else { Button(L("Tailscale 与手机配对…")) { network = true } }
        if host.isEmpty && !m.catalog.hidden.isEmpty {
            Button(L("显示已隐藏的 Worktree")) { m.change { $0.hidden.removeAll() }; m.scan() }
        }
    }

    private func hostHeader(_ host: String, count: Int) -> some View {
        let name = host.isEmpty ? HostPicker.localName : host
        let online = m.snapshots[host] != nil && m.errors[host] == nil
        return HStack(spacing: 6) {
            Button {
                if hostSelection == host { hostSelection = nil }
                m.fold(host)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: shown(host) ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .medium)).frame(width: 12)
                    Image(systemName: host.isEmpty ? "desktopcomputer" : "network")
                    Text(verbatim: name).lineLimit(1).truncationMode(.middle).help(name)
                    Text("\(count)").font(.system(size: 11)).monospacedDigit().foregroundStyle(.white.opacity(0.49)).fixedSize().padding(.leading, 2)
                    Spacer(minLength: 2)
                    if m.isConnecting(host) {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.mini).accessibilityHidden(true)
                            Text(L("连接中…")).font(.system(size: 10.5))
                        }.fixedSize()
                    } else {
                        Circle().fill(online ? Ink.mint : Color.secondary).frame(width: 6, height: 6)
                            .help(online ? L("Rex 在线") : L("未连接"))
                    }
                }.frame(height: 34).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if host.isEmpty && m.connected.isEmpty {
                ProjectFilters(activeOnly: $activeOnly, showWorktrees: $showWorktrees)
            }
            Menu { hostMenu(host) } label: {
                Image(systemName: "ellipsis").font(.system(size: 10)).foregroundStyle(.white.opacity(0.5)).frame(width: 22, height: 24).contentShape(Rectangle())
            }.menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize()
                .accessibilityLabel(L("管理主机")).help(L("管理主机"))
        }
        .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.65))
        .padding(.horizontal, 12).overlay(alignment: .bottom) { Color.white.opacity(0.045).frame(height: 1) }
        .contextMenu { hostMenu(host) }
    }

    private func section(_ host: String) -> some View {
        let projects = host.isEmpty ? m.catalog.projects : m.remotes[host]?.projects ?? []
        let snapshot = m.snapshots[host]
        let connecting = m.isConnecting(host)
        let open = activeOnly ? Set(projects.filter { snapshot?.session($0)?.tabs?.isEmpty == false }.map(\.path)) : nil
        let branches = ProjectBranch.tree(projects, showWorktrees: showWorktrees, openPaths: open,
                                          revealing: revealedWorktree?.host == host ? revealedWorktree?.path : nil)
        let extra = (snapshot?.sessions ?? []).filter { s in
            (!activeOnly || s.tabs?.isEmpty == false) && !projects.contains { s.label.hasSuffix($0.suffix) }
        }
        return HostSection {
            hostHeader(host, count: branches.count)
        } rows: {
            if shown(host) {
                VStack(alignment:.leading,spacing:1) {
                    if let error = m.errors[host] {
                        Button(L("重新连接")) {
                            m.reconnect(host)
                        }.help(error).padding(.leading,20)
                    }
                    if !host.isEmpty && !connecting && snapshot != nil && m.remotes[host] == nil {
                        Text(L("未读取到远端项目，仅显示会话")).font(.caption).foregroundStyle(.secondary).padding(.leading,20)
                    }
                    if activeOnly && branches.isEmpty && extra.isEmpty && !connecting && m.errors[host] == nil {
                        Text(L("没有打开的终端")).font(.caption).foregroundStyle(.secondary).padding(.leading, 20).frame(height: 26)
                    }
                    ForEach(branches) { branch in
                        projectRow(host, branch.root, branch.children)
                        if shown(host + "|" + branch.root.path) {
                            ForEach(branch.children) { child in
                                projectRow(host,child,[]).padding(.leading,21)
                            }
                        }
                    }
                    if !extra.isEmpty {
                        Text(L("其他会话")).font(.caption).foregroundStyle(.secondary).padding(.leading,18).padding(.top,12)
                        ForEach(extra) { s in
                            Line(icon:"rectangle.stack",title:s.label,color:.secondary) { m.open(host,session:s) }.padding(.leading,14)
                            tabs(host,s)
                        }
                    }
                    if host.isEmpty && projects.allSatisfy({ $0.isHome }) && !activeOnly {
                        Button { m.add() } label: {
                            HStack(spacing:7) {
                                AddProjectIcon()
                                Text(L("添加目录或拖入文件夹")).font(.callout)
                            }.padding(10).frame(maxWidth:.infinity)
                                .background(Ink.mint.opacity(0.06),in:RoundedRectangle(cornerRadius:8))
                        }.buttonStyle(.plain).padding(6)
                    }
                }.padding(.leading,17).padding(.vertical, 2)
                .overlay(alignment:.leading) { Rectangle().fill(Ink.seam).frame(width:1).padding(.leading,11) }
                .padding(.horizontal, 8)
            }
        }
    }

    func indicator(_ tabs:[Tab]) -> String? {
        if tabs.contains(where: { $0.state == "blocked" }) { return L("等待") }
        if tabs.contains(where: { $0.state == "error" }) { return L("异常") }
        if tabs.contains(where: { $0.state == "working" }) { return L("运行") }
        if tabs.contains(where: { $0.state == "done" && m.read[$0.id] != $0.stamp }) { return L("未读") }
        return nil
    }
    @ViewBuilder func projectRow(_ host:String,_ p:Project,_ children:[Project]) -> some View {
        let key = host + "|" + p.path
        let session = m.snapshots[host]?.session(p)
        let peers = host.isEmpty ? m.catalog.projects : m.remotes[host]?.projects ?? []
        let duplicate = peers.contains { $0.parent == p.parent && $0.name == p.name && $0.path != p.path }
        let current = session != nil && m.selected?.host == host && m.selected?.session == session?.id
        let related = ([p] + children).flatMap { m.snapshots[host]?.session($0)?.tabs ?? [] }
        HStack(spacing:0) {
            if session != nil || !children.isEmpty { disclosure(key,enabled:true) }
            else { Spacer().frame(width:16) }
            Line(icon:p.parent == nil ? "folder.fill" : "arrow.triangle.branch",
                 title:p.name,color:Ink.accent(p,in:peers),small:p.parent != nil,detail:indicator(related),
                 subtitle:duplicate ? URL(fileURLWithPath:p.path).lastPathComponent : nil,
                 isProject:p.parent == nil,isHome:p.usesHomeIcon(local:host.isEmpty)) {
                m.open(host,project:p)
            }
            Menu { launchMenu(host,p) } label: { Image(systemName:"plus") }
                .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize().help(L("新建标签"))
                .opacity(hovered == key ? 1 : 0)
                .overlay {
                    if hovered != key, let count = session?.tabs?.count, count > 0 {
                        Text("\(count)").font(.system(size:11)).monospacedDigit()
                            .foregroundStyle(.secondary).fixedSize().allowsHitTesting(false)
                    }
                }
        }.padding(.trailing,5)
        .background(Ink.mint.opacity(current && !shown(key) ? 0.10 : 0),in:RoundedRectangle(cornerRadius:6))
        .contentShape(Rectangle())
        .onHover { inside in if inside { hovered = key } else if hovered == key { hovered = nil } }
        .help(p.path)
        .contextMenu {
            launchMenu(host,p)
            Divider()
            Button(L("复制路径")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(p.path,forType:.string) }
            if host.isEmpty {
                if p.parent == nil && FileManager.default.fileExists(atPath:p.path + "/.git") {
                    Button(L("新建 Worktree…")) { m.newTree(p) }
                }
                Button(L("在 Finder 中显示")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:p.path)]) }
                Button(L("重命名")) { m.rename(p) }
                if !p.isHome {
                    Button(L("上移")) { m.change { $0.move(p.path,-1) } }
                    Button(L("下移")) { m.change { $0.move(p.path,1) } }
                    Divider()
                    Button(p.parent == nil ? L("从列表移除，保留文件") : L("隐藏 Worktree")) { m.change { $0.remove(p) } }
                }
            }
        }
        if shown(key), let session { tabs(host,session) }
    }
    @ViewBuilder func launchMenu(_ host:String,_ p:Project) -> some View {
        ForEach(Launch.allCases.filter { $0 != .pi || host.isEmpty },id:\.self) { item in
            Button(item.title) { m.open(host,project:p,launch:item) }
        }
    }
    @ViewBuilder func tabs(_ host:String,_ s:Session) -> some View {
        ForEach(s.tabs ?? []) { tab in
            let selected = m.selected?.host == host && m.selected?.session == s.id && m.selected?.tab == tab.id
            let block = selected ? m.selected?.block : nil
            let mark = tab.agentMark(in: block)
            Line(icon:"terminal",title:s.agentTitle(tab,in:block),color:.secondary,small:true,detail:indicator([tab]),agent:mark,
                 loading:!agentsView && tab.agentWorking(in:block),inset:41,close:{
                m.closeFromSidebar(host,session:s,tab:tab)
            }) {
                m.open(host,session:s,tab:tab)
            }.contextMenu {
                Button(L("重命名标签")) { m.renameTab(host,s,tab) }
                Button(L("关闭标签…"),role:.destructive) { m.closeFromSidebar(host,session:s,tab:tab) }
                    .disabled(m.busy)
            }
                .help(s.agentTitle(tab))
                .background(Ink.mint.opacity(locatedTab == host + "|" + tab.id ? 0.24 : selected ? 0.11 : 0),
                            in:RoundedRectangle(cornerRadius:6))
                .id(host + "|" + tab.id)
        }
    }
}
