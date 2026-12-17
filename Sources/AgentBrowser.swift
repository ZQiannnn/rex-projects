import SwiftUI

extension Model {
    var agentList:AgentList {
        let entries = allHosts.flatMap { host in
            AgentEntry.entries(host:host,projects:host.isEmpty ? catalog.projects : remotes[host]?.projects ?? [],
                               snapshot:snapshots[host],read:read)
        }
        return AgentList(entries:entries.sorted { $0.stamp == $1.stamp ? $0.id < $1.id : $0.stamp > $1.stamp })
    }
}

private extension AgentGroup {
    var color:Color {
        switch self {
        case .blocked: .orange
        case .error: .red
        case .working: Ink.mint
        case .unread: Color(red:0.40,green:0.76,blue:1)
        case .done: .green
        case .idle,.unknown: .secondary
        }
    }
}

struct SidebarSwitcher: View {
    @Binding var agents:Bool
    let list:AgentList

    var body:some View {
        HStack(spacing:2) {
            segment(false)
            segment(true)
        }
        .padding(3).background(Ink.pane.opacity(0.65),in:RoundedRectangle(cornerRadius:8))
        .padding(.horizontal,10).padding(.vertical,5)
    }

    private func segment(_ agent:Bool) -> some View {
        let selected = agents == agent
        let label = agent ? "Agents" : L("项目")
        let badge = agent ? list.badge : nil
        var tip = label + (agent ? "   ⌥⌘2" : "   ⌥⌘1")
        if let badge { tip += " · " + badge.group.title + " " + String(badge.count) }
        return Button { agents = agent } label: {
            HStack(spacing:6) {
                Image(systemName:agent ? "person.2" : "square.grid.2x2").font(.system(size:11,weight:.medium))
                Text(label).font(.system(size:12,weight:.medium))
                if let badge {
                    Text(String(badge.count)).font(.system(size:10,weight:.semibold)).monospacedDigit()
                        .foregroundStyle(badge.group.color).padding(.horizontal,4).frame(minWidth:16,minHeight:15)
                        .background(badge.group.color.opacity(0.15),in:Capsule())
                }
            }
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .frame(maxWidth:.infinity,minHeight:25)
            .background(.white.opacity(selected ? 0.115 : 0),in:RoundedRectangle(cornerRadius:6))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(tip)
    }
}

struct AgentBrowser: View {
    @ObservedObject var m:Model
    let entries:[AgentEntry]
    let history:[AgentHistory]
    let filtering:Bool
    let visible:Bool
    let reveal:(AgentEntry) -> Void
    @State private var collapsed:Set<AgentGroup> = [.idle,.done]
    @State private var hovered:String?
    @State private var pinned:[AgentEntry]?
    @State private var historyExpanded = true
    @AppStorage("agentHistoryFraction") private var historyFraction = 0.28
    @GestureState private var draggedHeight:CGFloat?

    private var selectedCompletion:String? {
        guard visible, let selected = m.selected else { return nil }
        return entries.first {
            $0.group == .done && $0.host == selected.host && $0.block == selected.block
        }?.id
    }

    var body:some View {
        GeometryReader { area in
            let height = max(0,area.size.height - 10)
            let split = !entries.isEmpty && (historyExpanded || filtering)
            let base = historyHeight(height * historyFraction,in:height)
            VStack(spacing:0) {
                if !entries.isEmpty || history.isEmpty { liveList }
                if !history.isEmpty {
                    if !entries.isEmpty {
                        Divider().frame(height:10)
                            .contentShape(Rectangle())
                            .onHover { over in
                                if over && split { NSCursor.resizeUpDown.push() }
                                else if NSCursor.current == .resizeUpDown { NSCursor.pop() }
                            }
                            .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global)
                                .updating($draggedHeight) { value,state,transaction in
                                    transaction.disablesAnimations = true
                                    state = historyHeight(base - value.translation.height,in:height)
                                }
                                .onEnded { value in
                                    guard height > 0 else { return }
                                    historyFraction = historyHeight(base - value.translation.height,in:height) / height
                                })
                            .allowsHitTesting(split)
                    }
                    HistorySection(rows:history,filtering:filtering,expanded:$historyExpanded) { item in
                        m.open("",project:item.project,launch:item.session.launch,resumeID:item.id)
                    }
                    .frame(height:split ? (draggedHeight ?? base) : nil)
                }
            }
        }
    }

    private func historyHeight(_ proposed:CGFloat,in height:CGFloat) -> CGFloat {
        let minimum = min(86,height/2)
        return max(minimum,min(proposed,height - minimum))
    }

    private var liveList:some View {
        ScrollViewReader { reader in
            list.task(id:selectedCompletion) {
                guard let id = selectedCompletion else { return }
                // Marking a task read moves it into a different section. Release
                // the hover snapshot and wait for the new row before scrolling.
                pinned = nil
                collapsed.remove(.done)
                await Task.yield()
                guard !Task.isCancelled else { return }
                reader.scrollTo(id)
            }
        }
    }

    private var list:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:1) {
                if entries.isEmpty && history.isEmpty {
                    Text(filtering ? L("没有匹配的 Agent") : L("暂无 Rex Agent 会话"))
                        .font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth:.infinity).padding(.vertical,22)
                }
                ForEach(AgentGroup.allCases,id:\.self) { group in
                    let rows = (pinned ?? entries).filter { $0.group == group }
                    if !rows.isEmpty {
                        let expanded = filtering || !collapsed.contains(group)
                        Button {
                            if !collapsed.insert(group).inserted { collapsed.remove(group) }
                        } label: {
                            HStack(spacing:7) {
                                if !filtering {
                                    Image(systemName:expanded ? "chevron.down" : "chevron.right")
                                        .font(.system(size:9,weight:.medium)).frame(width:10)
                                }
                                Circle().fill(group.color).frame(width:6,height:6)
                                Text(group.title)
                                Text(String(rows.count)).monospacedDigit().foregroundStyle(.tertiary)
                                Spacer()
                            }.font(.system(size:11.5,weight:.medium)).foregroundStyle(.secondary)
                                .padding(.horizontal,6).frame(height:29).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(filtering).padding(.top,4)
                        if expanded {
                            ForEach(rows) { entry in
                                row(entry).id(entry.id)
                            }
                        }
                    }
                }
            }.padding(.horizontal,8).padding(.bottom,10)
                // Don't move a task under the pointer while the user chooses it.
                .onHover { inside in pinned = inside && visible ? entries : nil }
        }
        .onChange(of:visible) { _,_ in pinned = nil; hovered = nil }
        .onChange(of:filtering) { _,_ in pinned = nil }
        .onChange(of:entries.map(\.id)) { _,ids in
            if let pinned, Set(ids) != Set(pinned.map(\.id)) { self.pinned = nil }
        }
        // A stationary pointer must not keep completed tasks in "Running".
        .task(id:entries.map { $0.id + $0.group.rawValue + $0.stamp + $0.title }) {
            guard pinned != nil else { return }
            try? await Task.sleep(for:.seconds(1))
            if !Task.isCancelled { pinned = nil }
        }
    }

    private func row(_ entry:AgentEntry) -> some View {
        let selected = m.selected?.host == entry.host && m.selected?.block == entry.block
        return Button { m.openAgent(entry) } label: {
            HStack(spacing:9) {
                if let mark = AgentMark(rawValue:entry.agent.lowercased()) { AgentIcon(mark:mark,size:16) }
                VStack(alignment:.leading,spacing:3) {
                    AgentTitle(title:entry.title,loading:visible && entry.tab.agentWorking(in:entry.block))
                        .font(.system(size:12,weight:.medium)).lineLimit(1)
                    Text(entry.subtitle).font(.system(size:10.5)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength:0)
                if entry.group == .unread { Circle().fill(entry.group.color).frame(width:6,height:6) }
            }
            .padding(.horizontal,9).frame(height:45)
            .background(selected ? Ink.mint.opacity(0.11) : .white.opacity(hovered == entry.id ? 0.07 : 0),in:RoundedRectangle(cornerRadius:6))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .help(entry.title + "\n" + entry.subtitle)
            .onHover { over in hovered = over ? entry.id : nil }
            .contextMenu {
                Button(L("在项目树中定位")) { reveal(entry) }
                Button(L("重命名标签")) { m.renameTab(entry.host,entry.session,entry.tab) }
                Divider()
                let split = (entry.tab.tiles?.count ?? 0) > 1
                Button(split ? L("关闭分屏…") : L("关闭标签…"),role:.destructive) {
                    if let target = m.agentTarget(entry) {
                        m.closeTab(target,entry.session,entry.tab,block:split ? entry.block : nil)
                    }
                }.disabled(m.busy)
            }
    }
}

private struct HistorySection: View {
    let rows:[AgentHistory]
    let filtering:Bool
    @Binding var expanded:Bool
    let open:(AgentHistory) -> Void
    @State private var limit = 20
    @State private var hovered:UUID?

    var body:some View {
        VStack(spacing:0) {
            header.padding(.horizontal,8)
            if expanded || filtering {
                ScrollView {
                    VStack(spacing:1) { historyRows }
                        .padding(.horizontal,8).padding(.bottom,10)
                }
                .scrollBounceBehavior(.basedOnSize,axes:.vertical)
            }
        }
    }

    private var header:some View {
        Button { expanded.toggle() } label: {
            HStack(spacing:7) {
                if !filtering {
                    Image(systemName:expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size:9,weight:.medium)).frame(width:10)
                }
                Image(systemName:"clock.arrow.circlepath")
                Text(L("历史会话"))
                Text(String(rows.count)).monospacedDigit().foregroundStyle(.tertiary)
                Spacer()
            }.font(.system(size:11.5,weight:.medium)).foregroundStyle(.secondary)
                .padding(.horizontal,6).frame(height:32).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(filtering)
    }

    @ViewBuilder private var historyRows:some View {
        ForEach(rows.prefix(limit)) { row in
            let item = row.session
            Button { open(row) } label: {
                HStack(spacing:9) {
                    if let mark = AgentMark(rawValue:item.agent.lowercased()) {
                        AgentIcon(mark:mark,size:16)
                    }
                    VStack(alignment:.leading,spacing:3) {
                        Text(item.title).font(.system(size:12)).lineLimit(1)
                        HStack(spacing:4) {
                            Text(row.project.name + " · " + item.agent).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength:0)
                            Text(verbatim:item.updated.formatted(Date.RelativeFormatStyle(presentation:.named,unitsStyle:.abbreviated)
                                .locale(Locale(identifier:AppLanguage.english ? "en" : "zh-Hans")))).fixedSize()
                        }.font(.system(size:10.5)).foregroundStyle(.secondary)
                    }
                }.padding(.horizontal,9).frame(height:45)
                    .background(.white.opacity(hovered == item.id ? 0.07 : 0),in:RoundedRectangle(cornerRadius:6))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .onHover { over in hovered = over ? item.id : nil }
                .help(L("恢复会话") + " · " + item.title + "\n" + item.path)
        }
        if rows.count > limit {
            Button(L("显示更多历史会话")) { limit += 20 }
                .font(.callout).buttonStyle(.plain).foregroundStyle(.secondary)
                .frame(maxWidth:.infinity,minHeight:30)
        }
    }
}
