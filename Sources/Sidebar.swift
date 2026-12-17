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
    var close: (() -> Void)? = nil
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if isProject { ProjectMark(name:title,tint:color,isHome:isHome) }
                else if let agent { AgentIcon(mark:agent,size:14).frame(width:17) }
                else { Image(systemName: icon).font(.system(size:12)).foregroundStyle(color).frame(width: 17) }
                VStack(alignment:.leading,spacing:1) {
                    Group {
                        if agent != nil { AgentTitle(title:title,loading:loading) }
                        else { Text(title) }
                    }.font(.system(size:CGFloat(fontSize) - (small ? 0.5 : 0),weight:.regular))
                        .foregroundStyle(.primary.opacity(small ? 0.84 : 0.95))
                        .lineLimit(1).truncationMode(.middle)
                    if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                }
                Spacer(minLength: 1)
                if hover && close != nil { Color.clear.frame(width:19,height:1) }
                else if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            .padding(.horizontal,5).frame(height: subtitle != nil ? 37 : small ? 24 : 27)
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

struct Sidebar: View {
    @ObservedObject var m: Model
    @AppStorage("showProjectWorktrees") private var showWorktrees = true
    @AppStorage("agentsView") private var agentsView = false
    @State private var query = ""
    @State private var agentQuery = ""
    @State private var locatedTab: String?
    @State private var network = false
    @State private var hovered: String?
    @FocusState private var searching: Bool
    @State private var dropTarget = false
    var body: some View {
        let list = m.agentList
        let matches = list.matching(agentQuery)
        let history = agentsView ? AgentHistory.rows(m.history,projects:m.catalog.projects,live:list.entries,query:agentQuery) : []
        let search = agentsView ? $agentQuery : $query
        VStack(spacing: 0) {
            HStack {
                Color.clear.frame(width:70,height:1)
                Spacer()
                if m.busy && m.closing == nil { ProgressView().controlSize(.small) }
                if !agentsView {
                    Button { showWorktrees.toggle() } label: {
                        Image(systemName:"arrow.triangle.branch")
                            .font(.system(size:12,weight:.medium))
                            .foregroundStyle(showWorktrees ? Ink.mint : Color.secondary)
                            .frame(width:24,height:22)
                            .background(Ink.mint.opacity(showWorktrees ? 0.13 : 0),in:RoundedRectangle(cornerRadius:5))
                            .frame(width:38,height:33)
                            .contentShape(Rectangle())
                    }
                    .help(showWorktrees ? L("隐藏项目树中的 Worktree") : L("显示项目树中的 Worktree"))
                    .padding(.trailing,-7) // Expand into the gap without moving the icon or adjacent buttons.
                    .accessibilityLabel(L("显示项目树中的 Worktree"))
                    .accessibilityAddTraits(showWorktrees ? .isSelected : [])
                }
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
                                m.open("",project:row.project,launch:row.session.launch,resumeID:row.id)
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
                        Agents(m:m,availableHeight:area.size.height)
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
        var keys = [entry.host]
        if let project = entry.project {
            keys.append(entry.host + "|" + project.path)
            if let parent = project.parent {
                showWorktrees = true
                keys.append(entry.host + "|" + parent)
            }
        }
        for key in keys where m.collapsed.contains(key) { m.fold(key) }
        agentsView = false
        locatedTab = entry.host + "|" + entry.tab.id
    }

    private var projectTree: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment:.leading,spacing:1) {
                    if query.isEmpty {
                        ForEach(m.allHosts,id:\.self) { host in section(host) }
                    } else {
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
                }.padding(8)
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

    func matches(_ s: String) -> Bool { query.isEmpty || s.localizedCaseInsensitiveContains(query) }
    func shown(_ key:String) -> Bool { !query.isEmpty || !m.collapsed.contains(key) }
    func disclosure(_ key:String, enabled:Bool) -> some View {
        Button { m.fold(key) } label: {
            Image(systemName: shown(key) ? "chevron.down" : "chevron.right")
                .font(.system(size:9,weight:.medium)).foregroundStyle(.secondary)
                .frame(width:16,height:24).contentShape(Rectangle())
        }.buttonStyle(.plain).opacity(enabled ? 1 : 0).disabled(!enabled)
    }
    @ViewBuilder func section(_ host:String) -> some View {
        let projects = host.isEmpty ? m.catalog.projects : m.remotes[host]?.projects ?? []
        let snapshot = m.snapshots[host]
        let extra = (snapshot?.sessions ?? []).filter { s in !projects.contains { s.label.hasSuffix($0.suffix) } && matches(s.label) }
        HStack(spacing:5) {
            Image(systemName:shown(host) ? "chevron.down" : "chevron.right").font(.system(size:9,weight:.medium)).frame(width:12)
            Image(systemName:host.isEmpty ? "desktopcomputer" : "network")
            Text(host.isEmpty ? (Host.current().localizedName ?? L("本机")) : host).lineLimit(1)
            Spacer()
            Circle().fill(snapshot != nil ? Ink.mint : Color.secondary).frame(width:7,height:7)
                .help(snapshot != nil ? L("Rex 在线") : L("未连接"))
        }.font(.system(size:11.5,weight:.medium)).foregroundStyle(.secondary).padding(.vertical,5).padding(.trailing,8)
        .contentShape(Rectangle()).onTapGesture { m.fold(host) }
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            if host.isEmpty && !m.catalog.hidden.isEmpty {
                Button(L("显示已隐藏的 Worktree")) { m.change { $0.hidden.removeAll() }; m.scan() }
            }
        }
        if shown(host) {
          VStack(alignment:.leading,spacing:1) {
            if let error = m.errors[host] {
                Button(L("重新连接")) {
                    m.refresh(full:true)
                }.help(error).padding(.leading,20)
            }
            if !host.isEmpty && snapshot != nil && m.remotes[host] == nil {
                Text(L("未读取到远端项目，仅显示会话")).font(.caption).foregroundStyle(.secondary).padding(.leading,20)
            }
            ForEach(projects.filter { $0.parent == nil }) { p in
                let children = showWorktrees ? projects.filter { $0.parent == p.path } : []
                let visible = children.filter { matches($0.name + " " + $0.path) }
                if matches(p.name + " " + p.path) || !visible.isEmpty {
                    projectRow(host,p,children)
                    if shown(host + "|" + p.path) {
                        ForEach(matches(p.name + " " + p.path) ? children : visible) { child in
                            projectRow(host,child,[]).padding(.leading,21)
                        }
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
            if host.isEmpty && projects.allSatisfy({ $0.isHome }) && query.isEmpty {
                Button { m.add() } label: {
                    HStack(spacing:7) {
                        AddProjectIcon()
                        Text(L("添加目录或拖入文件夹")).font(.callout)
                    }.padding(10).frame(maxWidth:.infinity)
                        .background(Ink.mint.opacity(0.06),in:RoundedRectangle(cornerRadius:8))
                }.buttonStyle(.plain).padding(6)
            }
          }.padding(.leading,15)
           .overlay(alignment:.leading) { Rectangle().fill(Ink.seam).frame(width:1).padding(.leading,6) }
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
                .opacity(hovered == key || (m.selected?.session == session?.id && session != nil) ? 1 : 0)
        }.padding(.trailing,5)
        .background(.white.opacity(session != nil && m.selected?.session == session?.id ? 0.08 : 0),in:RoundedRectangle(cornerRadius:6))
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
            let name = tab.foregroundAgent(in:block)
            let mark = name.flatMap { AgentMark(rawValue:$0.lowercased()) }
            Line(icon:"terminal",title:s.agentTitle(tab),color:.secondary,small:true,detail:indicator([tab]),agent:mark,
                 loading:!agentsView && tab.agentWorking(in:block),close:{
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
                            in:RoundedRectangle(cornerRadius:6)).padding(.leading,37)
                .id(host + "|" + tab.id)
        }
    }
}
