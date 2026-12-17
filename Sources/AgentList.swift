import Foundation

enum AgentGroup: String, CaseIterable {
    case blocked, error, working, unread, idle, done, unknown

    var title:String {
        switch self {
        case .blocked: L("等待操作")
        case .error: L("异常")
        case .working: L("运行中")
        case .unread: L("已完成未读")
        case .idle: L("空闲")
        case .done: L("已读完成")
        case .unknown: L("未上报")
        }
    }
}

struct AgentEntry: Identifiable {
    let host: String
    let project: Project?
    let session: Session
    let tab: Tab
    let block, agent, title, stamp: String
    let group: AgentGroup
    var id: String { host + "|" + tab.id + "|" + block }
    var subtitle: String {
        [project?.name ?? session.label,agent,host].filter { !$0.isEmpty }.joined(separator:" · ")
    }

    static func entries(host:String, projects:[Project], snapshot:Snapshot?, read:[String:String]) -> [Self] {
        var result = [Self]()
        for session in snapshot?.sessions ?? [] {
            let project = projects.first { session.label.hasSuffix($0.suffix) }
            for (index,tab) in (session.tabs ?? []).enumerated() {
                // A tab's label and last OSC report can survive the agent. Only
                // list foreground agents, with the report for that exact pane.
                guard let agents = tab.liveAgents else { continue }
                for (block,agent) in agents {
                    let report = tab.reports?[block]
                    let stamp = report?.stamp ?? ""
                    var group = AgentGroup(rawValue:report?.state ?? "") ?? .unknown
                    if group == .done {
                        let seen = read[block] ?? (agents.count == 1 ? read[tab.id] : nil)
                        if seen != stamp { group = .unread }
                    }
                    var name = tab
                    name.task = report?.task
                    if agents.count > 1 || tab.block != block { name.terminalTitle = nil }
                    let fallback = L("%@ · 新会话 %d",agent,index+1)
                    var title = name.topic ?? fallback
                    if agents.count > 1, let position = tab.tiles?.firstIndex(where:{ $0.id == block }) {
                        title += " · " + L("分屏 %d",position+1)
                    }
                    result.append(Self(host:host,project:project,session:session,tab:tab,block:block,
                                       agent:agent,title:title,stamp:stamp,group:group))
                }
            }
        }
        return result
    }
}

struct AgentList {
    let entries: [AgentEntry]

    static let spinnerFrames = Array("⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏")

    static func withoutSpinner(_ title:String) -> String {
        guard let first = title.first, spinnerFrames.contains(first),
              title.dropFirst().first == " " else { return title }
        return String(title.dropFirst(2))
    }

    var badge: (group:AgentGroup,count:Int)? {
        for group in [AgentGroup.blocked,.error,.unread,.working] {
            let count = entries.filter { $0.group == group }.count
            if count > 0 { return (group,count) }
        }
        return nil
    }

    func matching(_ query:String) -> [AgentEntry] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let filtered = entries.filter { item in
            let text = [item.title,item.subtitle,item.project?.path ?? "",item.group.title].joined(separator:" ")
            return words.allSatisfy { text.localizedCaseInsensitiveContains($0) }
        }
        return AgentGroup.allCases.flatMap { group in filtered.filter { $0.group == group } }
    }
}

struct AgentHistory: Identifiable {
    let project:Project
    let session:SavedSession
    var id:UUID { session.id }

    // SavedSession.read returns newest first. Skip one record per live pane,
    // leaving older conversations with the same name accessible.
    static func rows(_ history:[SavedSession],projects:[Project],live:[AgentEntry],query:String) -> [Self] {
        guard !history.isEmpty else { return [] }
        let byPath = Dictionary(projects.map { ($0.path,$0) },uniquingKeysWith:{ first,_ in first })
        var active = [[String]:Int]()
        for entry in live where entry.host.isEmpty {
            guard let path = entry.project?.path else { continue }
            var tab = entry.tab
            tab.task = tab.reports?[entry.block]?.task
            if tab.block != entry.block { tab.terminalTitle = nil }
            guard let topic = tab.reportedTopic ?? tab.topic else { continue }
            active[[path,entry.agent,topic],default:0] += 1
        }
        let words = query.split(whereSeparator:\.isWhitespace).map(String.init)
        return history.compactMap { session in
            guard let project = byPath[session.path] else { return nil }
            let key = [session.path,session.agent,session.title]
            if let count = active[key], count > 0 {
                active[key] = count-1
                return nil
            }
            if !words.isEmpty {
                let text = (key + [project.name,session.id.uuidString]).joined(separator:" ")
                guard words.allSatisfy({ text.localizedCaseInsensitiveContains($0) }) else { return nil }
            }
            return Self(project:project,session:session)
        }
    }
}
