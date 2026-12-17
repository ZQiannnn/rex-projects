import AppKit
import UserNotifications

extension AgentEntry {
    func notificationID(_ instance:String?) -> String {
        AgentNotifications.prefix + [instance ?? "",host,session.id,tab.id,block,agent].joined(separator:"|")
    }
}

struct AgentAttention {
    private var waiting = Set<String>()
    private var instance:String?
    private var initialized = false

    mutating func update(host:String,snapshot:Snapshot?,active:Bool,projects:[Project] = []) -> (send:[String:AgentEntry],remove:Set<String>) {
        guard let snapshot, snapshot.incomplete != true else {
            initialized = false
            defer { waiting.removeAll() }
            return ([:],waiting)
        }
        let notify = initialized && instance == snapshot.instance && !active
        instance = snapshot.instance
        initialized = true
        var current = Set<String>()
        var send = [String:AgentEntry]()
        // Only a live foreground agent's own report counts. Titles, timestamps
        // and other panes in the same tab may change while a prompt is open.
        for entry in AgentEntry.entries(host:host,projects:projects,snapshot:snapshot,read:[:]) where entry.group == .blocked {
            let id = entry.notificationID(instance)
            current.insert(id)
            if notify && !waiting.contains(id) { send[id] = entry }
        }
        let remove = waiting.subtracting(current)
        waiting = current
        return (send,remove)
    }
}

@MainActor
final class AgentNotifications {
    nonisolated static let prefix = "agent-input."
    private var hosts = [String:AgentAttention]()
    private var pending = [String:Task<Void,Never>]()

    func update(host:String,snapshot:Snapshot?,projects:[Project]) {
        let changes = hosts[host,default:AgentAttention()].update(host:host,snapshot:snapshot,active:NSApp.isActive,projects:projects)
        if snapshot == nil { hosts[host] = nil }
        if !changes.remove.isEmpty {
            for id in changes.remove { pending.removeValue(forKey:id)?.cancel() }
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers:Array(changes.remove))
            center.removeDeliveredNotifications(withIdentifiers:Array(changes.remove))
        }
        for (id,entry) in changes.send {
            let title = [entry.project?.name,entry.agent].compactMap { $0 }.joined(separator:" · ")
            pending[id] = Task {
                defer { if !Task.isCancelled { pending[id] = nil } }
                guard !Task.isCancelled, !NSApp.isActive else { return }
                let center = UNUserNotificationCenter.current()
                guard (try? await center.requestAuthorization(options:[.alert,.sound])) == true,
                      !Task.isCancelled, !NSApp.isActive else { return }
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = L("等待操作")
                content.userInfo = ["host":host]
                content.sound = .default
                try? await center.add(UNNotificationRequest(identifier:id,content:content,trigger:nil))
            }
        }
    }
}
