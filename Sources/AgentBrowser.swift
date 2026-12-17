import SwiftUI

extension Model {
    var agentList:AgentList {
        let entries = allHosts.flatMap { host in
            guard var snapshot = snapshots[host] else { return [AgentEntry]() }
            remoteHistory[host]?.identify(&snapshot)
            return AgentEntry.entries(host:host,projects:host.isEmpty ? catalog.projects : remotes[host]?.projects ?? [],
                               snapshot:snapshot,read:read)
        }
        return AgentList(entries:entries.sorted { $0.stamp == $1.stamp ? $0.id < $1.id : $0.stamp > $1.stamp })
    }
}

extension AgentGroup {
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
    @State private var collapsed = Set((UserDefaults.standard.stringArray(forKey:"collapsedAgentGroups")
        ?? ["idle","done"]).compactMap(AgentGroup.init(rawValue:)))
    @State private var restoredPosition = false
    @State private var hovered:String?
    @State private var pinned:[AgentEntry]?
    @AppStorage("agentHistoryExpanded") private var historyExpanded = true
    @AppStorage("agentHistoryFraction") private var historyFraction = 0.28
    @GestureState private var draggedHeight:CGFloat?

    private struct RevealTarget: Equatable {
        let id:String
        let group:AgentGroup
    }

    private var revealTarget:RevealTarget? {
        guard visible, let selected = m.selected,
              let entry = entries.first(where: {
                  $0.host == selected.host && $0.tab.id == selected.tab && $0.block == selected.block
              }) else { return nil }
        return RevealTarget(id:entry.id,group:entry.group)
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
                    HistorySection(rows:history,filtering:filtering,expanded:$historyExpanded,
                                   busy:m.busy,deleting:!m.deletingHistory.isEmpty,delete:m.deleteHistory) { item in
                        m.open(item.host,project:item.project,launch:item.session.launch,resumeID:item.id)
                    }
                    .frame(height:split ? (draggedHeight ?? base) : nil)
                }
            }
        }
        .onChange(of:collapsed) { _,groups in
            UserDefaults.standard.set(groups.map(\.rawValue),forKey:"collapsedAgentGroups")
        }
    }

    private func historyHeight(_ proposed:CGFloat,in height:CGFloat) -> CGFloat {
        let minimum = min(86,height/2)
        return max(minimum,min(proposed,height - minimum))
    }

    private var liveList:some View {
        ScrollViewReader { reader in
            let target = revealTarget
            list.task(id:target) {
                guard let target else { return }
                let restoring = !restoredPosition && m.restoredSelection != nil
                guard restoring || target.group == .idle || target.group == .done else { return }
                restoredPosition = true
                // The same pane can move from done to idle. Follow that move
                // without undoing a manual collapse on title or stamp updates.
                pinned = nil
                if !restoring { collapsed.remove(target.group) }
                await Task.yield()
                guard !Task.isCancelled else { return }
                if !filtering && collapsed.contains(target.group) {
                    reader.scrollTo(target.group)
                } else {
                    reader.scrollTo(target.id)
                }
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
                        }.buttonStyle(.plain).disabled(filtering).padding(.top,4).id(group)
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
        .onChange(of:entries.map(\.id).sorted()) { _,_ in pinned = nil }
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
        let fork = entry.tab.codexSessions?[entry.block].map { id in
            m.history.contains { $0.id == id && $0.isCodexFork }
        } ?? false
        return Button { m.openAgent(entry) } label: {
            HStack(spacing:9) {
                if let mark = AgentMark(rawValue:entry.agent.lowercased()) { AgentIcon(mark:mark,size:16) }
                VStack(alignment:.leading,spacing:3) {
                    AgentTitle(title:entry.title,loading:visible && entry.tab.agentWorking(in:entry.block))
                        .font(.system(size:12,weight:.medium)).lineLimit(1)
                    Text(entry.subtitle + (fork ? " · Fork" : "")).font(.system(size:10.5)).foregroundStyle(.secondary)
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
    let busy:Bool
    let deleting:Bool
    let delete:([SavedSession]) -> Void
    let open:(AgentHistory) -> Void
    @State private var limit = 20
    @State private var hovered:String?
    @State private var selecting = false
    @State private var selection = Set<UUID>()
    private var shown:[AgentHistory] { Array((selecting ? rows.filter { $0.host.isEmpty } : rows).prefix(limit)) }
    private var selectedItems:[SavedSession] { shown.filter { selection.contains($0.id) }.map(\.session) }

    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:8) {
                if deleting {
                    header
                    ProgressView().controlSize(.mini)
                } else if selecting {
                    Button {
                        selection = selection.count == shown.count ? [] : Set(shown.map(\.id))
                    } label: {
                        Image(systemName:selection.count == shown.count ? "checkmark.square.fill" : "square")
                        Text(L("已选 %d",selection.count)).monospacedDigit()
                    }.help(L("全选或取消选择当前显示的 %d 条会话",shown.count))
                    Spacer()
                    Button(SavedSession.removalTitle(selectedItems),role:.destructive) {
                        delete(selectedItems)
                    }.disabled(selection.isEmpty || busy)
                    Button(L("取消")) { selection.removeAll(); selecting = false }
                } else {
                    header
                    if rows.contains(where:{ $0.host.isEmpty }) {
                        Button(L("多选")) { expanded = true; selecting = true }
                            .foregroundStyle(.secondary).disabled(busy)
                    }
                }
            }.buttonStyle(.plain).font(.system(size:11.5,weight:.medium))
                .padding(.leading,8).padding(.trailing,15).frame(height:32)
                .onChange(of:shown.map(\.id)) { _,ids in selection.formIntersection(ids) }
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
        ForEach(shown,id:\.rowKey) { row in
            let item = row.session
            let hovering = row.host.isEmpty && hovered == row.rowKey && !selecting && !deleting
            Button {
                if !selecting { open(row) }
                else if !selection.insert(item.id).inserted { selection.remove(item.id) }
            } label: {
                HStack(spacing:9) {
                    if selecting {
                        Image(systemName:selection.contains(item.id) ? "checkmark.square.fill" : "square")
                            .foregroundStyle(selection.contains(item.id) ? Ink.mint : Color.secondary)
                    }
                    if let mark = AgentMark(rawValue:item.agent.lowercased()) {
                        AgentIcon(mark:mark,size:16)
                    }
                    VStack(alignment:.leading,spacing:3) {
                        Text(item.title).font(.system(size:12)).lineLimit(1)
                        HStack(spacing:4) {
                            Text(row.subtitle).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength:0)
                            Text(verbatim:item.updated.formatted(Date.RelativeFormatStyle(presentation:.named,unitsStyle:.abbreviated)
                                .locale(Locale(identifier:AppLanguage.english ? "en" : "zh-Hans")))).fixedSize()
                        }.font(.system(size:10.5)).foregroundStyle(.secondary)
                    }
                }.padding(.leading,9).padding(.trailing,hovering ? 32 : 9).frame(height:45)
                    .background(.white.opacity(hovered == row.rowKey ? 0.07 : 0),in:RoundedRectangle(cornerRadius:6))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .disabled(busy || deleting)
                .overlay(alignment:.trailing) {
                    if hovering {
                        Button { delete([item]) } label: {
                            Image(systemName:item.historyIcon).font(.system(size:12))
                                .frame(width:30,height:36).contentShape(Rectangle())
                        }.buttonStyle(.plain).foregroundStyle(.secondary).disabled(busy)
                            .help(item.historyAction).accessibilityLabel(item.historyAction)
                    }
                }
                .contextMenu {
                    if row.host.isEmpty && !selecting && !deleting {
                        Button(item.historyAction,role:item.isCodexBase ? nil : .destructive) { delete([item]) }.disabled(busy)
                    }
                }
                .onHover { over in hovered = over ? row.rowKey : nil }
                .help((selecting ? "" : L("恢复会话") + " · ") + item.title + "\n" + item.path)
        }
        if rows.count > limit {
            Button(L("显示更多历史会话")) { limit += 20 }
                .font(.callout).buttonStyle(.plain).foregroundStyle(.secondary)
                .frame(maxWidth:.infinity,minHeight:30)
        }
    }
}
