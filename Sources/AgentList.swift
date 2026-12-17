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

    var waitingForWriter: Bool {
        agent == "Codex" && tab.codexWaitingForWriter?[block] == true
    }

    var historyTopic:String? {
        var pane = tab
        pane.task = pane.reports?[block]?.task
        if pane.block != block { pane.terminalTitle = nil }
        return (pane.reportedTopic ?? pane.topic).map(Tab.withoutSpinner)
    }

    // Limit the fallback to a verified Codex lock screen and one matching
    // sibling. A name alone cannot distinguish a fork from its parent.
    func writerCandidate(in entries: [AgentEntry]) -> AgentEntry? {
        guard waitingForWriter else { return nil }
        let matches = entries.filter {
            $0.host == host && $0.session.id == session.id && $0.agent == agent &&
            !$0.waitingForWriter && $0.title == title
        }
        guard matches.count == 1, let candidate = matches.first else { return nil }
        if let id = tab.sessionID(in: block), candidate.tab.sessionID(in: candidate.block) != id { return nil }
        return candidate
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
                    let fallback = L("%@ · 新会话 %d",agent,index+1)
                    var title = tab.topic(in:block) ?? fallback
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

    // A resumed chat can have several foreground terminals. Preserve every
    // pane in the project tree but give the conversation one place in Agents.
    init(entries:[AgentEntry]) {
        struct Key:Hashable { let host,agent:String; let id:UUID }
        var indices = [Key:Int]()
        var result = [AgentEntry]()
        func rank(_ group:AgentGroup) -> Int {
            switch group {
            case .blocked: 4
            case .error: 3
            case .working: 2
            case .unknown: 0
            default: 1
            }
        }
        for item in entries {
            if item.writerCandidate(in: entries) != nil { continue }
            guard let id = item.tab.sessionID(in:item.block) else { result.append(item); continue }
            let key = Key(host:item.host,agent:item.agent,id:id)
            if let i = indices[key] {
                let old = result[i]
                if (rank(item.group),item.stamp) > (rank(old.group),old.stamp) { result[i] = item }
            } else {
                indices[key] = result.count
                result.append(item)
            }
        }
        self.entries = result
    }

    var badge: (group:AgentGroup,count:Int)? {
        for group in [AgentGroup.blocked,.error,.unread,.working] {
            let count = entries.filter { $0.group == group }.count
            if count > 0 { return (group,count) }
        }
        return nil
    }

    func resumeTarget(host:String, agent:String, id:UUID, history:[SavedSession]) -> AgentEntry? {
        let candidates = entries.filter { $0.host == host && $0.agent == agent && !$0.waitingForWriter }
        if let exact = candidates.first(where:{ $0.tab.sessionID(in:$0.block) == id }) { return exact }
        // Already-running Pi versions predate registration. Only reuse an
        // unambiguous legacy pane; never redirect a known fork by its title.
        guard agent == "Pi", let saved = history.first(where:{ $0.agent == agent && $0.id == id }),
              !history.contains(where:{ $0.agent == agent && $0.path == saved.path &&
                  $0.title == saved.title && $0.id != id }) else { return nil }
        let legacy = candidates.filter { $0.project?.path == saved.path && $0.tab.sessionID(in:$0.block) == nil &&
            $0.historyTopic == saved.title }
        return legacy.count == 1 ? legacy.first : nil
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
    let host:String
    var id:UUID { session.id }
    var rowKey:String { host + "|" + id.uuidString }
    var subtitle:String { [project.name,session.historyAgent,host].filter { !$0.isEmpty }.joined(separator:" · ") }

    // Prefer the exact session even when a fork copied its parent's title.
    // Where no ID is available, consume one title match per live pane, newest first.
    static func rows(_ history:[SavedSession],projects:[Project],live:[AgentEntry],query:String,host:String = "") -> [Self] {
        guard !history.isEmpty else { return [] }
        let byPath = Dictionary(projects.map { ($0.path,$0) },uniquingKeysWith:{ first,_ in first })
        var active = [[String]:Int]()
        var running = Set<UUID>()
        for entry in live where entry.host == host {
            if let id = entry.tab.sessionID(in:entry.block) {
                running.insert(id)
                continue
            }
            guard let path = entry.project?.path, let topic = entry.historyTopic else { continue }
            active[[path,entry.agent,topic],default:0] += 1
        }
        let words = query.split(whereSeparator:\.isWhitespace).map(String.init)
        return history.compactMap { session in
            if running.contains(session.id) { return nil }
            guard let project = byPath[session.path] else { return nil }
            let key = [session.path,session.agent,session.title]
            if let count = active[key], count > 0 {
                active[key] = count-1
                return nil
            }
            if !words.isEmpty {
                let text = (key + [host,project.name,session.id.uuidString]).joined(separator:" ")
                guard words.allSatisfy({ text.localizedCaseInsensitiveContains($0) }) else { return nil }
            }
            return Self(project:project,session:session,host:host)
        }
    }
}
