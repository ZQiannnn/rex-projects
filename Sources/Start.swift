import SwiftUI

struct ProjectMark: View {
    let name: String
    let tint: Color
    let isHome: Bool
    var size: CGFloat = 19
    var body: some View {
        Group {
            if isHome { Image(systemName:"house.fill") }
            else { Text(String(name.prefix(1)).uppercased()) }
        }.font(.system(size:size*0.53,weight:.medium,design:.rounded))
            .foregroundStyle(tint)
            .frame(width:size,height:size)
            .background(tint.opacity(0.15),in:RoundedRectangle(cornerRadius:size*0.27))
    }
}

struct AddProjectIcon: View {
    var body: some View {
        Image(systemName:"folder.fill.badge.plus")
            .symbolRenderingMode(.palette)
            .foregroundStyle(Ink.mint,Color.white.opacity(0.8))
            .font(.system(size:15,weight:.medium))
            .frame(width:21,height:21)
    }
}

private struct StartRow: View {
    let project: Project
    let tint: Color
    let live: Int
    let local: Bool
    let historyCount: Int
    @Binding var expanded: Bool
    let open: (Launch?) -> Void
    @State private var hover = false
    var body: some View {
        HStack(spacing:9) {
            Button { open(nil) } label: {
                HStack(spacing:12) {
                    ProjectMark(name:project.name,tint:tint,isHome:project.usesHomeIcon(local:local),size:28)
                    VStack(alignment:.leading,spacing:3) {
                        Text(project.name).font(.system(size:13,weight:.regular))
                        Text((project.path as NSString).abbreviatingWithTildeInPath)
                            .font(.system(size:11,design:.monospaced)).foregroundStyle(.secondary)
                    }.lineLimit(1).truncationMode(.middle)
                    Spacer(minLength:0)
                    if live > 0 {
                        Circle().fill(Ink.mint).frame(width:6,height:6)
                        Text(localizedCount(live, "%d 个标签", singular: "1 tab")).font(.caption).foregroundStyle(.secondary)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if historyCount > 0 {
                Button { expanded.toggle() } label: {
                    HStack(spacing:5) {
                        Image(systemName:"clock.arrow.circlepath")
                        Text(String(historyCount)).monospacedDigit()
                        Image(systemName:expanded ? "chevron.up" : "chevron.down").font(.system(size:9))
                    }.font(.system(size:11.5)).foregroundStyle(expanded ? Ink.mint : .secondary)
                        .padding(.horizontal,6).frame(height:27).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .help(expanded ? L("收起历史会话") : L("查看全部历史会话 (%d)",historyCount))
                    .accessibilityLabel(L("查看全部历史会话 (%d)",historyCount))
            }
            Menu {
                ForEach(Launch.allCases.filter { local || $0 != .pi },id:\.self) { action in
                    Button(action.title) { open(action) }
                }
            } label: { Image(systemName:"plus") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(L("新建标签"))
        }.padding(.horizontal,12).frame(height:55)
            .background(.white.opacity(hover ? 0.065 : 0),in:RoundedRectangle(cornerRadius:8))
            .onHover { hover = $0 }
    }
}

struct Start: View {
    @ObservedObject var m: Model
    @State private var query = ""
    @State private var resultsPosition = ScrollPosition(edge:.top)
    @FocusState private var focused:Bool
    @State private var showAll = false
    @State private var expanded = Set<String>()

    var body: some View {
        let groups = m.results(for:query,home:true)
        let searching = !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        GeometryReader { area in
            let compact = area.size.height < 560
            VStack(alignment:.leading,spacing:0) {
                HStack(spacing:18) {
                    Image(nsImage:NSApp.applicationIconImage).resizable()
                        .frame(width:compact ? 58 : 78,height:compact ? 58 : 78)
                    VStack(alignment:.leading,spacing:5) {
                        Text("Rex Projects").font(.system(size:compact ? 25 : 30,weight:.semibold,design:.rounded))
                        HStack(spacing:7) {
                            Circle().fill(m.snapshots[""] != nil ? Ink.mint : .gray).frame(width:6,height:6)
                            Text(Host.current().localizedName ?? L("本机")).lineLimit(1)
                            Text("·")
                            Text(localizedCount(m.catalog.projects.filter { $0.parent == nil }.count, "%d 个项目", singular: "1 project"))
                        }.font(.system(size:12)).foregroundStyle(.secondary)
                    }
                }.padding(.leading,11)
                HStack(spacing:12) {
                    Button { m.add() } label: {
                        HStack(spacing:9) {
                            AddProjectIcon()
                            Text(L("添加项目"))
                            Spacer(minLength:0)
                            if area.size.width > 500 { Text("⌘O").foregroundStyle(.secondary).font(.callout) }
                        }.padding(.horizontal,15).frame(width:min(310,max(124,(area.size.width-68)*0.43)),height:44)
                            .background(.white.opacity(0.045),in:RoundedRectangle(cornerRadius:9))
                            .overlay(RoundedRectangle(cornerRadius:9).stroke(Ink.seam))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    HStack(spacing:9) {
                        Image(systemName:"magnifyingglass").foregroundStyle(Ink.mint)
                        TextField("",text:$query)
                            .textFieldStyle(.plain).focused($focused)
                            .overlay(alignment:.leading) {
                                if query.isEmpty && !focused {
                                    Text(area.size.width < 600 ? L("搜索项目或会话") : L("搜索项目、分支或 Agent 会话"))
                                        .foregroundStyle(.primary.opacity(0.85)).lineLimit(1)
                                        .allowsHitTesting(false).accessibilityHidden(true)
                                }
                            }
                            .accessibilityLabel(L("搜索项目、分支或 Agent 会话"))
                            .onSubmit { groups.first?.openFirst(m) }
                            .onExitCommand { if query.isEmpty { focused = false } else { query = "" } }
                            .onChange(of:m.searchRequest) { _,_ in focused = true }
                        if query.isEmpty { Text("⌘P").font(.callout).foregroundStyle(.secondary) }
                        else { Button { query = ""; focused = true } label: {
                            Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)
                        }.buttonStyle(.plain) }
                    }.padding(.horizontal,15).frame(height:44)
                        .background(.white.opacity(0.045),in:RoundedRectangle(cornerRadius:9))
                        .overlay(RoundedRectangle(cornerRadius:9).stroke(focused ? Ink.mint.opacity(0.55) : Ink.seam))
                }.font(.system(size:13)).padding(.top,compact ? 16 : 30)
                HStack {
                    Text(searching ? L("搜索结果") : L("最近与常用项目"))
                    Spacer()
                    if !searching && groups.count > 5 {
                        Button(showAll ? L("收起项目") : L("全部项目")) { showAll.toggle() }.buttonStyle(.plain)
                    }
                }.font(.system(size:12,weight:.medium)).foregroundStyle(.secondary)
                    .padding(.horizontal,12).padding(.top,compact ? 18 : 32).padding(.bottom,8)
                Rectangle().fill(Ink.seam).frame(height:1)
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:0) {
                        if groups.isEmpty && searching {
                            Text(L("没有匹配的项目或会话")).foregroundStyle(.secondary)
                                .frame(maxWidth:.infinity).padding(.vertical,36)
                        }
                        ForEach(groups.prefix(searching || showAll ? groups.count : 5)) { group in
                            // Keep one stable child per project while history loads or expands.
                            VStack(alignment:.leading,spacing:0) {
                                let p = group.project
                                if !group.host.isEmpty { Text(group.host).font(.caption).foregroundStyle(.secondary).padding(.leading,12) }
                                let showing = searching || expanded.contains(group.id)
                                if p.parent != nil {
                                    Label(p.name,systemImage:"arrow.triangle.branch")
                                        .font(.caption).foregroundStyle(.secondary)
                                        .padding(.leading,12).padding(.top,8)
                                } else {
                                    StartRow(project:p,tint:Ink.accent(p,in:m.catalog.projects),
                                             live:group.session?.tabs?.count ?? 0,local:group.host.isEmpty,
                                             historyCount:searching ? 0 : group.saved.count,
                                             expanded:Binding(get:{ expanded.contains(group.id) },set:{ value in
                                                 if value { expanded.insert(group.id) } else { expanded.remove(group.id) }
                                             })) { launch in
                                        m.open(group.host,project:p,launch:launch)
                                    }
                                }
                                if !group.live.isEmpty || (showing && !group.saved.isEmpty) {
                                    SessionRows(m:m,group:group,showHistory:showing)
                                        .padding(.trailing,6).padding(.bottom,7)
                                }
                            }
                        }
                    }.padding(.vertical,4)
                }.scrollIndicators(.automatic)
                    .scrollPosition($resultsPosition)
                    .onChange(of:query) { _,_ in resultsPosition.scrollTo(edge:.top) }
            }.frame(maxWidth:700,maxHeight:650).padding(.horizontal,28).padding(.vertical,min(32,area.size.height*0.045))
                .frame(maxWidth:.infinity,maxHeight:.infinity)
        }.background(RadialGradient(colors:[Ink.mint.opacity(0.055),.clear],center:.init(x:0.3,y:0),startRadius:0,endRadius:520))
            .background(Ink.pane)
            .task(id:m.catalog.projects.map(\.path)) { m.refreshHistory() }
    }
}
