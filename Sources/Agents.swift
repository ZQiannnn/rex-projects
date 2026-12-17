import SwiftUI

// Keep the animation out of the title used for search, history and renaming.
struct AgentTitle: View {
    let title:String
    let loading:Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body:some View {
        // A title can keep its last frame even after the agent stops working.
        let text = AgentList.withoutSpinner(title)
        if loading && !reduceMotion {
            TimelineView(.animation(minimumInterval:0.12)) { tick in
                let frames = AgentList.spinnerFrames
                let index = Int(tick.date.timeIntervalSinceReferenceDate / 0.12) % frames.count
                Text(verbatim:String(frames[index]) + " " + text)
            }.accessibilityLabel(text)
        } else {
            Text(text)
        }
    }
}

struct Agents: View {
    @ObservedObject var m: Model
    let availableHeight:CGFloat
    @AppStorage("showAgents") private var expanded = true
    @AppStorage("projectAgentsHeight") private var savedHeight = 0.0
    @GestureState private var draggedHeight:CGFloat?

    private func listHeight(_ proposed:CGFloat) -> CGFloat {
        // Reserve the divider, header and padding, plus room for the project tree.
        let maximum = max(0,availableHeight - 41 - 86)
        return min(maximum,max(46,proposed))
    }

    private struct Entry: Identifiable {
        let host, name, agent: String
        let session: Session
        let tab: Tab
        var id:String { host + "|" + tab.id }
        var status: String {
            if tab.stamp.isEmpty { return L("未上报") }
            return ["working":L("运行中"),"idle":L("空闲"),"blocked":L("等待操作"),"done":L("已完成"),"error":L("异常")][tab.state] ?? L("未知")
        }
        var color: Color {
            switch tab.state {
            case "blocked": return .orange
            case "working": return Ink.mint
            case "error": return .red
            case "done": return .green
            default: return .secondary
            }
        }
    }
    private var entries: [Entry] {
        var result: [Entry] = []
        for host in m.allHosts {
            let projects = host.isEmpty ? m.catalog.projects : m.remotes[host]?.projects ?? []
            for s in m.snapshots[host]?.sessions ?? [] {
                let label = projects.first { s.label.hasSuffix($0.suffix) }?.name ?? s.label
                for t in s.tabs ?? [] {
                    guard let agent = t.agent else { continue }
                    result.append(Entry(host:host,name:label,agent:agent,session:s,tab:t))
                }
            }
        }
        return result.sorted { $0.tab.stamp > $1.tab.stamp }
    }

    var body: some View {
        let agents = entries
        let base = listHeight(savedHeight > 0 ? CGFloat(savedHeight) : CGFloat(min(agents.count,3) * 46))
        Divider().overlay {
            if expanded && !agents.isEmpty {
                Color.clear.frame(height:10).contentShape(Rectangle())
                    .onHover { over in
                        if over { NSCursor.resizeUpDown.push() }
                        else { NSCursor.pop() }
                    }
                    .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global)
                        .updating($draggedHeight) { value,state,transaction in
                            transaction.disablesAnimations = true
                            state = listHeight(base - value.translation.height)
                        }
                        .onEnded { value in
                            savedHeight = listHeight(base - value.translation.height)
                        })
            }
        }.zIndex(1)
        VStack(spacing:4) {
            Button { expanded.toggle() } label: {
                HStack(spacing:7) {
                    Text("Agents").font(.system(size:11.5,weight:.medium))
                    Text("\(agents.count)").font(.system(size:10.5)).monospacedDigit()
                    Spacer()
                    let working = agents.filter { $0.tab.state == "working" }.count
                    if working > 0 {
                        HStack(spacing:4) {
                            Circle().fill(Ink.mint).frame(width:5,height:5)
                            Text(L("%d 运行中", working)).font(.system(size:10,weight:.regular))
                                .monospacedDigit().foregroundStyle(.secondary)
                        }.fixedSize()
                    }
                    Image(systemName:expanded ? "chevron.down" : "chevron.right").font(.caption)
                }.foregroundStyle(.secondary).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.horizontal,6).frame(height:24)
            if expanded {
                if agents.isEmpty {
                    HStack {
                        Image(systemName:"terminal")
                        Text(L("暂无 Rex Agent 会话"))
                        Spacer()
                    }.font(.callout).foregroundStyle(.secondary).padding(.horizontal,6).frame(height:30)
                } else {
                    ScrollView {
                        VStack(spacing:2) {
                            ForEach(agents) { a in
                                Button { m.open(a.host,session:a.session,tab:a.tab) } label: {
                                    HStack(spacing:9) {
                                        AgentIcon(mark:AgentMark(rawValue:a.agent.lowercased()) ?? .codex)
                                        VStack(alignment:.leading,spacing:3) {
                                            AgentTitle(title:a.session.agentTitle(a.tab),loading:a.tab.agentWorking())
                                                .font(.system(size:12)).lineLimit(1)
                                            Text([a.host,a.name,a.agent].filter{ !$0.isEmpty }.joined(separator:" · "))
                                                .lineLimit(1).font(.system(size:10.5)).foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength:0)
                                        Text(a.status).font(.system(size:10,weight:.regular)).foregroundStyle(a.color).fixedSize()
                                    }.padding(.horizontal,7).frame(height:44).contentShape(Rectangle())
                                        .background(.white.opacity(m.selected?.host == a.host && m.selected?.tab == a.tab.id ? 0.08 : 0),in:RoundedRectangle(cornerRadius:6))
                                }.buttonStyle(.plain).help(a.session.agentTitle(a.tab))
                                    .contextMenu { Button(L("重命名标签")) { m.renameTab(a.host,a.session,a.tab) } }
                            }
                        }
                    }.frame(height:draggedHeight ?? base)
                }
            }
        }.padding(.horizontal,9).padding(.vertical,6)
    }
}
