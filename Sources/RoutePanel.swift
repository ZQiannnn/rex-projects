import SwiftUI

func routeProviderName(_ info: [String:Any]) -> String {
    if info["provider_missing"] as? Bool == true { return L("未配置 API") }
    return info["provider_name"] as? String ?? "API"
}

struct ControllerChoice: Equatable, Identifiable {
    let id, name:String
    let active:Bool
}

@MainActor
final class RoutePanelState: ObservableObject {
    weak var owner: AgentRouteApp?
    let updates = AppUpdates()
    @Published var snapshot: [String:Any] = [:]
    struct PiChoice: Identifiable {
        let id, name: String
        let available: Bool
    }
    var piSelection: String { snapshot["pi"] as? String ?? "local" }
    var piChoices: [PiChoice] {
        var choices = [PiChoice(id:"local", name:L("Pi 原有配置"), available:true)]
        for row in snapshot["providers"] as? [[String:Any]] ?? [] {
            guard let id = row["id"] as? String, let name = row["name"] as? String else { continue }
            let ready = row["has_key"] as? Bool == true
            choices.append(PiChoice(id:"provider:" + id, name:name + (ready ? "" : L("（未配置密钥）")), available:ready))
        }
        return choices
    }
    var piName: String {
        piChoices.first { $0.id == piSelection }?.name ?? L("供应商不存在")
    }

    struct Exit: Equatable {
        var name = ""
        var state = L("检查中")
        var chain = [String]()
        var alarm = false
        var protectNew: Bool?
        var tint: Color { alarm ? .orange : protectNew == true ? Ink.mint : .secondary }
    }
    @Published var exit = Exit()
    @Published var changingProtection = false
    var protection: Binding<Bool> {
        Binding(get: { self.exit.protectNew == true },
                set: { self.owner?.setProtection($0) })
    }
    @Published var controllers: [ControllerChoice] = []
    func setExit(name:String,state:String,chain:[String],alarm:Bool,protectNew:Bool?) {
        let next = Exit(name:name,state:state,chain:chain,alarm:alarm,protectNew:protectNew)
        if next != exit { exit = next }
    }
    func change(_ agent:String,_ value:String,provider:Bool = false) {
        let sender = NSMenuItem()
        sender.representedObject = [agent,value]
        if provider { owner?.selectProvider(sender) } else { owner?.selectRoute(sender) }
    }

}

struct RoutePanel: View {
    @ObservedObject var state: RoutePanelState
    var body: some View {
        GeometryReader { area in
            let compact = area.size.width < 940
            HStack(spacing:compact ? 8 : 14) {
                Button { state.owner?.reloadNow() } label: {
                    if compact { Image(systemName:"arrow.triangle.branch") }
                    else { Label("AI Route",systemImage:"arrow.triangle.branch").fontWeight(.semibold) }
                }.buttonStyle(.plain).help(L("刷新本机额度与出口"))
                Rectangle().fill(Ink.seam).frame(width:1,height:14)
                if let agents = state.snapshot["agents"] as? [String:[String:Any]] {
                    row("claude","Claude",agents["claude"] ?? [:],wide:area.size.width > 1070)
                    row("codex","Codex",agents["codex"] ?? [:],wide:area.size.width > 1070)
                    Menu {
                        ForEach(state.piChoices) { choice in
                            Button((choice.id == state.piSelection ? "✓  " : "") + choice.name) {
                                state.change("pi",choice.id)
                            }.disabled(!choice.available)
                        }
                        Divider()
                        Button(L("管理供应商…")) { state.owner?.openProviders() }
                    } label: {
                        HStack(spacing:5) {
                            AgentIcon(mark:.pi)
                            Text("Pi").fontWeight(.medium)
                            if area.size.width > 1300 && state.piSelection != "local" {
                                Text(state.piName).foregroundStyle(.secondary).frame(maxWidth:95)
                            }
                            Image(systemName:"chevron.down").foregroundStyle(.secondary).font(.caption2)
                        }.contentShape(Rectangle())
                    }.menuStyle(.button).buttonStyle(.plain).help(state.piName)
                } else { Text(L("等待路由状态")).foregroundStyle(.secondary) }
                Spacer(minLength:0)
                HStack(spacing:8) {
                    Toggle(isOn:state.protection) {
                        HStack(spacing:5) {
                            Image(systemName:state.exit.alarm ? "exclamationmark.triangle.fill" : "shield")
                                .foregroundStyle(state.exit.tint)
                            Text(L("出口保护")).fontWeight(.medium)
                        }.font(.system(size:12))
                    }
                    .toggleStyle(.switch).controlSize(.mini).tint(Ink.mint).fixedSize()
                    .disabled(state.changingProtection || state.exit.protectNew == nil)
                    exitMenu(compact:compact,wide:area.size.width > 1140)
                }
                Button { state.owner?.openSettings() } label: { Image(systemName:"slider.horizontal.3") }
                    .buttonStyle(.plain).help(L("设置…   ⌘,"))
                UpdateButton(updates:state.updates) { state.owner?.canRestartForUpdate() == true }
                    .layoutPriority(2)
            }.font(.system(size:12)).lineLimit(1).padding(.leading,14).padding(.trailing,9)
                .frame(maxWidth:.infinity,maxHeight:.infinity)
        }.frame(height:31).background(Ink.chrome)
    }

    private func exitMenu(compact:Bool,wide:Bool) -> some View {
        Menu {
            if !state.exit.name.isEmpty { Text(state.exit.name) }
            Text(L("本机 · ") + state.exit.state)
            if !state.exit.chain.isEmpty { Text(state.exit.chain.joined(separator:" → ")) }
            Divider()
            ForEach(state.controllers.filter { !$0.active }) { choice in
                Button(L("切换到 ") + choice.name + "…") { state.owner?.presentController(choice.id) }
            }
            Button(L("管理 Clash 控制器…")) { state.owner?.openControllers() }
        } label: {
            HStack(spacing:6) {
                if !state.exit.name.isEmpty && !compact {
                    Text(state.exit.name).truncationMode(.tail)
                }
                if wide || state.exit.alarm || state.exit.name.isEmpty {
                    Text(state.exit.state).foregroundStyle(state.exit.alarm ? Color.orange : Color.secondary)
                        .layoutPriority(1)
                }
                if !compact, !state.exit.alarm, let node = state.exit.chain.last {
                    Text(node).truncationMode(.middle).foregroundStyle(.secondary)
                }
                Image(systemName:"chevron.down").foregroundStyle(.secondary).font(.caption2).fixedSize()
            }.contentShape(Rectangle())
        }.menuStyle(.button).buttonStyle(.plain).accessibilityLabel(L("出口保护…")).help(L("本机 · ") + state.exit.state + " " + state.exit.chain.joined(separator:" → "))
    }

    @ViewBuilder func row(_ agent:String,_ title:String,_ info:[String:Any],wide:Bool) -> some View {
        let mode = info["mode"] as? String ?? ""
        let name = routeProviderName(info)
        let selected = info["provider_id"] as? String
        let providers = (state.snapshot["providers"] as? [[String:Any]] ?? []).filter {
            !(($0[agent+"_url"] as? String) ?? "").isEmpty
        }
        let available = providers.contains { $0["id"] as? String == selected && $0["has_key"] as? Bool == true }
        let target = info["route"] as? String == "chat" ? name : L("原生")
        let windows = info["windows"] as? [[String:Any]] ?? []
        let fresh = info["fresh"] as? Bool == true
        let reason = routeMessage(info["reason"] as? String ?? "")
        Menu {
            Text(L("下次启动 → ") + target)
            Text(reason)
            Divider()
            ForEach(["auto","native","chat"],id:\.self) { key in
                let text = key == "auto" ? L("自动") : key == "native" ? L("原生订阅") : "API · " + name
                Button((mode == key ? "✓  " : "") + text) { state.change(agent,key) }
                    .disabled(key == "chat" && !available)
            }
            Divider()
            Text(L("API 供应商"))
            ForEach(providers.indices,id:\.self) { idx in
                let p = providers[idx]
                let id = p["id"] as? String ?? ""
                let ready = p["has_key"] as? Bool == true
                Button((id == selected ? "✓  " : "") + (p["name"] as? String ?? id) + (ready ? "" : L("（未配置密钥）"))) {
                    state.change(agent,id,provider:true)
                }.disabled(!ready)
            }
            Button(L("管理供应商…")) { state.owner?.openProviders() }
        } label: {
            HStack(spacing:6) {
                AgentIcon(mark:agent == "claude" ? .claude : .codex)
                Text(title).fontWeight(.medium)
                Text(mode == "auto" ? (wide ? L("自动 → ") + target : L("自动")) : mode == "chat" ? name : L("原生"))
                    .foregroundStyle(.secondary).frame(maxWidth:wide ? 140 : 72).fixedSize(horizontal:true,vertical:false)
                if windows.isEmpty && wide { Text(L("暂无额度记录")).foregroundStyle(.tertiary) }
                ForEach(windows.indices.prefix(wide ? 2 : 1),id:\.self) { i in
                    let w = windows[i]
                    if let label = w["name"] as? String, let percent = w["remaining"] as? Double {
                        Text((wide ? label + " " : "") + "\(Int(percent.rounded()))%")
                            .foregroundStyle(fresh ? Ink.mint : .orange).monospacedDigit()
                    }
                }
                Image(systemName:"chevron.down").foregroundStyle(.secondary).font(.caption2)
            }.contentShape(Rectangle())
        }.menuStyle(.button).buttonStyle(.plain)
            .help(L("本机新会话 · ") + reason + (fresh || windows.isEmpty ? "" : L(" · 额度缓存已过期")))
    }
}
