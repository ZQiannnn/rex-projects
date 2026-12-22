import SwiftUI

extension Session {
    func agentTitle(_ tab:Tab, in block:String? = nil) -> String {
        if let topic = tab.topic(in:block ?? tab.block) { return topic }
        guard let agent = tab.foregroundAgent(in:block) ?? tab.agent else { return tab.title }
        let index = (tabs ?? []).firstIndex(where: { $0.id == tab.id }) ?? 0
        return L("%@ · 新会话 %d",agent,index + 1)
    }
}

struct ProjectResult: Identifiable {
    let host:String
    let project:Project
    let session:Session?
    let projectMatch:Bool
    let live:[Tab]
    let saved:[SavedSession]
    var id:String { host + "|" + project.path }
    @MainActor func openFirst(_ m:Model) {
        if projectMatch { m.open(host,project:project) }
        else if let tab = live.first { m.open(host,session:session,tab:tab) }
        else if let item = saved.first { m.open(host,project:project,launch:item.launch,resumeID:item.id) }
    }
}

extension Model {
    func results(for text:String, home:Bool = false) -> [ProjectResult] {
        let terms = text.split(whereSeparator:\.isWhitespace).map(String.init)
        func matches(_ value:String) -> Bool { terms.allSatisfy { value.localizedCaseInsensitiveContains($0) } }
        let savedRows = historyRows(live:agentList.entries,query:"")
        let historyByPath = Dictionary(grouping:savedRows,by:{ [$0.host,$0.project.path] })
        var results = [ProjectResult]()
        for host in allHosts {
            let projects = host.isEmpty ? catalog.projects : remotes[host]?.projects ?? []
            for p in projects {
                // Home lists only root folders. Keep matching worktree sessions searchable.
                let sessionsOnly = home && p.parent != nil
                if sessionsOnly && terms.isEmpty { continue }
                let session = snapshots[host]?.session(p)
                let context = [host,p.name,p.path].joined(separator:" ")
                let folderMatch = matches(context)
                let direct = !sessionsOnly && folderMatch
                let sessionContext = sessionsOnly && folderMatch ? "" : context
                let tabs = (session?.tabs ?? []).filter { $0.agent != nil || (!terms.isEmpty && !direct) }
                let live = tabs.filter { tab in
                    direct || matches([sessionContext,tab.agent,session?.agentTitle(tab),tab.reportedTopic].compactMap { $0 }.joined(separator:" "))
                }
                let saved = historyByPath[[host,p.path]]?.map(\.session) ?? []
                let filtered = saved.filter { row in
                    return direct || matches(sessionContext + " " + row.agent + " " + row.title + " " + row.id.uuidString)
                }
                if direct || !live.isEmpty || !filtered.isEmpty {
                    results.append(ProjectResult(host:host,project:p,session:session,projectMatch:direct,live:live,saved:filtered))
                }
            }
        }
        if !terms.isEmpty { return results.filter(\.projectMatch) + results.filter { !$0.projectMatch } }
        let pinned = results.filter { $0.host.isEmpty && $0.project.isHome }
        let recentRows = recent.compactMap { path in results.first { $0.host.isEmpty && $0.project.path == path } }
        let active = results.filter { $0.session != nil }
        let others = results.filter { $0.project.parent == nil } + results.filter { $0.project.parent != nil }
        var seen = Set<String>()
        return (pinned + recentRows + active + others).filter { seen.insert($0.id).inserted }
    }
}

struct SessionRows:View {
    @ObservedObject var m:Model
    let group:ProjectResult
    var showHistory:Bool
    var compact = false

    var body:some View {
        LazyVStack(alignment:.leading,spacing:1) {
            if let session = group.session {
                ForEach(group.live) { tab in
                    let loading = !compact && (tab.foregroundAgent() == "Claude" || tab.foregroundAgent() == "Pi") && tab.agentWorking()
                    row(tab.agent,session.agentTitle(tab),nil,tab.state,loading:loading) {
                        m.open(group.host,session:session,tab:tab)
                    }.contextMenu { Button(L("重命名标签")) { m.renameTab(group.host,session,tab) } }
                }
            }
            ForEach(showHistory ? group.saved : []) { item in
                row(item.agent,item.title,item.updated,nil) {
                    m.open(group.host,project:group.project,launch:item.launch,resumeID:item.id)
                }.contextMenu {
                    if group.host.isEmpty {
                        Button(item.historyAction,role:item.isCodexBase ? nil : .destructive) { m.deleteHistory([item]) }
                            .disabled(m.busy || !m.deletingHistory.isEmpty)
                    }
                }
            }
        }.padding(.leading,compact ? 16 : 43)
    }

    private func row(_ agent:String?,_ title:String,_ date:Date?,_ state:String?,loading:Bool = false,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            HStack(spacing:8) {
                if let mark = AgentMark(rawValue:agent?.lowercased() ?? "") { AgentIcon(mark:mark,size:13) }
                else { Image(systemName:"terminal").foregroundStyle(.secondary) }
                Group {
                    if loading { AgentTitle(title:title,loading:true) }
                    else { Text(title) }
                }.lineLimit(1).foregroundStyle(.primary.opacity(date == nil ? 0.94 : 0.78))
                Spacer(minLength:0)
                if let date {
                    if !compact {
                        Text(verbatim:date.formatted(Date.RelativeFormatStyle(presentation:.named,unitsStyle:.abbreviated)
                            .locale(Locale(identifier:AppLanguage.english ? "en" : "zh-Hans"))))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Image(systemName:"arrow.counterclockwise").foregroundStyle(.secondary).font(.system(size:10))
                } else {
                    Circle().fill(state == "blocked" ? Color.orange : state == "error" ? .red : Ink.mint)
                        .frame(width:5,height:5)
                }
            }.font(.system(size:12)).padding(.horizontal,9).frame(height:compact ? 25 : 30)
                .background(.white.opacity(hovered == title ? 0.055 : 0),in:RoundedRectangle(cornerRadius:5))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .help([agent,date == nil ? L("切换到会话") : L("恢复会话"),title].compactMap { $0 }.joined(separator:" · "))
            .onHover { over in hovered = over ? title : nil }
    }
    @State private var hovered:String?
}
