import SwiftUI

struct ProviderDraft: Equatable {
    var id: String?
    var name = ""
    var key = ""
    var hasKey = false
    var bypass = false
    var claudeURL = ""
    var claudeModel = ""
    var auth = "api_key"
    var codexURL = ""
    var codexModel = ""

    init(_ row:[String:Any] = [:]) {
        id = row["id"] as? String
        name = row["name"] as? String ?? ""
        hasKey = row["has_key"] as? Bool == true
        bypass = row["bypass_proxy"] as? Bool == true
        claudeURL = row["claude_url"] as? String ?? ""
        claudeModel = row["claude_model"] as? String ?? ""
        auth = row["claude_auth"] as? String == "bearer" ? "bearer" : "api_key"
        codexURL = row["codex_url"] as? String ?? ""
        codexModel = row["codex_model"] as? String ?? ""
    }
    var payload:[String:Any] {
        var values:[String:Any] = ["name":name,"api_key":key,"bypass_proxy":bypass,
            "claude_url":claudeURL,"claude_model":claudeModel,"claude_auth":auth,
            "codex_url":codexURL,"codex_model":codexModel]
        if let id { values["id"] = id }
        return values
    }
}

@MainActor final class ProviderEditor: ObservableObject {
    @Published private(set) var rows = [ProviderDraft]()
    @Published private(set) var selected = [String:String]()
    @Published private(set) var ready = false
    @Published var error = ""
    @Published var saved = false
    @Published var draft = ProviderDraft() {
        didSet { if draft != oldValue { error = ""; saved = false } }
    }
    private var original = ProviderDraft()
    private let changed: () -> Void
    init(changed:@escaping () -> Void) { self.changed = changed }

    var dirty:Bool { draft != original }
    func selectedBy(_ row:ProviderDraft) -> String {
        guard let id = row.id else { return "" }
        return ["Claude","Codex","Pi"].filter { selected[$0.lowercased()] == id }.joined(separator:" · ")
    }

    func load() async {
        error = ""
        let result = await Task.detached { backendRequest(["providers","list"]) }.value
        guard !Task.isCancelled else { return }
        guard let result, let items = result["providers"] as? [[String:Any]] else {
            error = (result?["error"] as? String).map(routeMessage) ?? L("未能读取本机供应商")
            return
        }
        rows = items.map(ProviderDraft.init)
        selected = result["selected_providers"] as? [String:String] ?? [:]
        fill(rows.first ?? ProviderDraft())
        ready = true
    }

    private func fill(_ row:ProviderDraft) {
        original = row
        draft = row
        saved = false
        error = ""
    }

    func select(_ row:ProviderDraft) {
        guard row.id != draft.id, canLeave() else { return }
        fill(row)
    }

    func canLeave() -> Bool {
        guard dirty else { return true }
        let prompt = NSAlert()
        prompt.messageText = L("保存对供应商的更改？")
        prompt.addButton(withTitle:L("保存"))
        prompt.addButton(withTitle:L("放弃更改"))
        prompt.addButton(withTitle:L("取消")).keyEquivalent = "\u{1b}"
        switch prompt.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertSecondButtonReturn: fill(original); return true
        default: return false
        }
    }

    @discardableResult func save() -> Bool {
        guard ready, dirty else { return false }
        let reply = backendRequest(["providers","save"],payload:draft.payload)
        guard let result = reply, let id = result["id"] as? String, result["error"] == nil else {
            error = (reply?["error"] as? String).map(routeMessage) ?? L("未能保存供应商")
            return false
        }
        let row = ProviderDraft(result)
        if let index = rows.firstIndex(where:{ $0.id == id }) { rows[index] = row }
        else { rows.append(row) }
        fill(row)
        saved = true
        changed()
        return true
    }

    func remove() {
        guard let id = original.id, selectedBy(original).isEmpty else { return }
        let prompt = NSAlert()
        prompt.messageText = L("删除「%@」？", original.name)
        prompt.informativeText = dirty ? L("将丢弃未保存的更改，并删除该供应商和本机密钥。") : L("同时删除该供应商的本机密钥。")
        prompt.addButton(withTitle:L("取消"))
        prompt.addButton(withTitle:L("删除")).hasDestructiveAction = true
        guard prompt.runModal() == .alertSecondButtonReturn else { return }
        let result = backendRequest(["providers","delete",id])
        guard let items = result?["providers"] as? [[String:Any]] else {
            error = (result?["error"] as? String).map(routeMessage) ?? L("删除失败")
            return
        }
        rows = items.map(ProviderDraft.init)
        selected = result?["selected_providers"] as? [String:String] ?? [:]
        fill(rows.first ?? ProviderDraft())
        changed()
    }
}
