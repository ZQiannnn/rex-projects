import SwiftUI

@MainActor final class ControllerWindow: NSWindowController {
    private let changed: () -> Void

    init(changed:@escaping () -> Void) {
        self.changed = changed
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:610,height:490),
                              styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
        window.title = L("出口保护")
        window.appearance = NSAppearance(named:.darkAqua)
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window:window)
    }
    required init?(coder:NSCoder) { fatalError() }
    func present(_ id:String?) {
        guard let window else { return }
        if !window.isVisible {
            window.contentView = NSHostingView(rootView:ControllerManager(initialID:id,changed:changed))
        }
        NSApp.activate(ignoringOtherApps:true)
        window.makeKeyAndOrderFront(nil)
    }
}

private struct ExitController: Identifiable {
    let id, name, address: String
    var displayName: String { id == "clearpath" ? L(name) : name }
    var displayAddress: String { ["clearpath","lumaroute"].contains(id) ? L(address) : address }
    var source = ""
    var ipc = false
    var removable = false
    var detail = ""
    init(_ row:[String:Any]) {
        source = row["source"] as? String ?? ""
        id = row["id"] as? String ?? source
        name = row["name"] as? String ?? ""
        address = row["address"] as? String ?? ""
        ipc = row["ipc"] as? Bool == true
        removable = row["removable"] as? Bool == true
        detail = [row["group"] as? String, row["port"] as? String].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator:" · ")
    }

    @MainActor static func localCandidates(_ detected:[Self], saved:[Self]) -> [Self] {
        var rows = detected.filter { row in !saved.contains { $0.address == row.address } }
        let known: Set<String> = ["clash verge","clash verge rev","clash party","mihomo party","clashx",
            "clashx pro","clashx.meta","flclash","flclash rs","sparkle","mihomo","myclash",
            "clash for windows","clearpath","lumaroute"]
        let workspace = NSWorkspace.shared
        var names = workspace.runningApplications.compactMap { app -> String? in
            guard app.activationPolicy != .prohibited, let title = app.localizedName,
                  known.contains(title.lowercased()) else { return nil }
            return title
        }
        // RS can have an empty controller address. Offer manual setup even
        // when it is closed, without starting it or guessing a port.
        if let url = workspace.urlForApplication(withBundleIdentifier:"com.follow.clash.rs"),
           FileManager.default.fileExists(atPath:url.path) {
            names.append("FlClash RS")
        }
        for title in names {
            let listed = (saved + detected + rows).contains { item in
                if title.lowercased().hasPrefix("flclash") {
                    return item.name.caseInsensitiveCompare(title) == .orderedSame
                }
                return item.name.localizedCaseInsensitiveContains(title)
            }
            if listed { continue }
            rows.append(Self(["id":"app-" + title, "name":title]))
        }
        return rows
    }
}

private struct ControllerManager: View {
    let initialID:String?
    let changed: () -> Void
    @State private var saved: [ExitController] = []
    @State private var found: [ExitController] = []
    @State private var current = ""
    @State private var adding = false
    @State private var advanced = false
    @State private var candidate: ExitController?
    @State private var name = ""
    @State private var address = ""
    @State private var secret = ""
    @State private var user = ""
    @State private var password = ""
    @State private var port = ""
    @State private var group = ""
    @State private var busy = false
    @State private var message = ""
    @State private var failed = false

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:9) {
                Image(systemName:"shield.lefthalf.filled").foregroundStyle(Ink.mint)
                Text(adding ? L("添加控制器") : L("Clash 控制器")).font(.system(size:15,weight:.medium))
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                if !adding {
                    Button { refresh() } label: { Label(L("自动检测"),systemImage:"arrow.clockwise") }
                    Button { edit(nil) } label: { Label(L("添加"),systemImage:"plus") }.buttonStyle(.borderedProminent)
                }
            }.padding(.horizontal,20).frame(height:56)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:10) {
                    if adding { form } else { list }
                }.padding(20).frame(maxWidth:.infinity,alignment:.leading)
            }
            Divider()
            HStack(spacing:12) {
                Text(message.isEmpty ? (adding ? L("保存不会切换当前出口。") : L("切换前将重新验证策略链。")) : message)
                    .font(.callout).foregroundStyle(failed ? Color.orange : Color.secondary)
                    .lineLimit(3).textSelection(.enabled)
                Spacer(minLength:0)
                if adding {
                    Button(L("取消")) { edit(nil); adding = false }.keyboardShortcut(.cancelAction)
                    Button(L("验证并保存")) { save() }.keyboardShortcut(.defaultAction)
                        .disabled(name.trimmingCharacters(in:.whitespaces).isEmpty || address.isEmpty)
                }
            }.padding(.horizontal,20).frame(height:60)
        }.disabled(busy).frame(width:610,height:490)
        .task { refresh(select:initialID) }
        .onDisappear { secret = ""; password = "" }
    }

    @ViewBuilder private var list: some View {
        Text(L("已配置")).foregroundStyle(.secondary)
        if saved.isEmpty && !busy { Text(L("还没有控制器，可添加本机或路由器的 Clash API。")).font(.callout) }
        ForEach(saved) { row in
            HStack(spacing:12) {
                Image(systemName:current == row.id ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(current == row.id ? Ink.mint : Color.secondary)
                description(row)
                Spacer()
                if row.removable && current != row.id {
                    Button { remove(row) } label: { Image(systemName:"trash") }.buttonStyle(.plain).help(L("移除配置"))
                }
                Button(current == row.id ? L("重新验证") : L("验证并切换…")) { confirm(row) }
            }.padding(12).background(.white.opacity(0.05),in:RoundedRectangle(cornerRadius:9))
        }
        Text(L("本机检测")).foregroundStyle(.secondary).padding(.top,8)
        ForEach(found) { row in
            HStack {
                Image(systemName:row.ipc ? "cable.connector" : "desktopcomputer").foregroundStyle(Ink.mint)
                description(row)
                Spacer()
                Button(row.address.isEmpty ? L("填写地址") : L("导入…")) { edit(row) }
            }.padding(.vertical,4)
        }
        if found.isEmpty && !busy {
            Text(L("未找到其他本机控制器。可在客户端开启外部控制后重新检测，或手动添加。"))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func description(_ row:ExitController) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(row.displayName).lineLimit(1)
            let detail = [row.displayAddress,row.detail].filter { !$0.isEmpty }.joined(separator:"   ")
            Text(detail.isEmpty ? L("检测到应用，未找到控制地址") : detail)
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
    }

    @ViewBuilder private var form: some View {
        Grid(alignment:.leading,horizontalSpacing:16,verticalSpacing:10) {
            GridRow { Text(L("名称")); TextField(L("例如 家庭软路由"),text:$name) }
            GridRow { Text(L("控制器")); TextField("127.0.0.1:9090",text:$address).disabled(candidate != nil) }
            if candidate?.ipc != true {
                GridRow { Text(L("密钥")); SecureField(candidate == nil ? L("控制器密钥") : L("留空使用该客户端的本机配置"),text:$secret) }
            }
        }
        if let candidate {
            Text(candidate.ipc ? L("通过本机 Unix 套接字连接。代理仍需启用 HTTP 或混合端口。") :
                    L("验证并保存时读取此配置的控制器密钥，仅保存在本机。"))
                .font(.callout).foregroundStyle(.secondary)
            Text("~/" + candidate.source).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        } else {
            Text(L("支持本机和私网 IPv4。仅在可信网络使用 HTTP。")).font(.callout).foregroundStyle(.secondary)
        }
        DisclosureGroup(L("高级设置"),isExpanded:$advanced) {
            Grid(alignment:.leading,horizontalSpacing:16,verticalSpacing:9) {
                GridRow { Text(L("代理端口")); TextField(L("自动检测"),text:$port) }
                GridRow { Text(L("代理用户名")); TextField(L("可选"),text:$user) }
                GridRow { Text(L("代理密码")); SecureField(L("可选，与控制器密钥不同"),text:$password) }
                GridRow { Text(L("AI 策略组")); TextField(L("按分流规则识别"),text:$group) }
            }.padding(.top,7)
        }.padding(.top,6)
    }

    private func edit(_ row:ExitController?) {
        candidate = row?.address.isEmpty == false ? row : nil
        name = row?.name ?? ""
        address = row?.address ?? ""
        secret = ""; user = ""; password = ""; port = ""; group = ""
        advanced = false
        message = ""; failed = false; adding = true
    }

    private func request(_ data:[String:Any], _ done:@escaping @MainActor ([String:Any])->Void) {
        busy = true; failed = false; message = ""
        Task { @MainActor in
            let reply = await Task.detached(priority:.userInitiated) {
                backendRequest(["egress","controllers"],payload:data)
            }.value
            busy = false
            guard let reply, reply["error"] == nil else {
                failed = true; message = (reply?["error"] as? String).map(routeMessage) ?? L("无法读取控制器设置")
                return
            }
            done(reply)
        }
    }

    private func refresh(_ info:String = "", select:String? = nil) {
        request(["action":"list"]) { result in
            saved = (result["items"] as? [[String:Any]] ?? []).map(ExitController.init)
            current = result["current"] as? String ?? ""
            let detected = (result["detected"] as? [[String:Any]] ?? []).map(ExitController.init)
            found = ExitController.localCandidates(detected, saved:saved)
            message = info
            if let select, let row = saved.first(where: { $0.id == select }) { confirm(row) }
        }
    }

    private func save() {
        let data:[String:Any] = ["action":"save","name":name,"controller":address,"source":candidate?.source ?? "",
                               "secret":secret,"username":user,"password":password,"proxy_port":port,"group":group]
        request(data) { result in
            edit(nil); adding = false
            changed()
            let chain = result["chain"] as? [String] ?? []
            refresh(L("已保存，当前出口未变。 ") + chain.joined(separator:" → "))
        }
    }

    private func remove(_ row:ExitController) {
        let alert = NSAlert()
        alert.messageText = L("移除「%@」？", row.displayName)
        alert.informativeText = L("仅移除本应用保存的控制器配置。")
        alert.addButton(withTitle:L("取消"))
        alert.addButton(withTitle:L("移除"))
        if alert.runModal() == .alertSecondButtonReturn {
            request(["action":"remove","id":row.id]) { _ in changed(); refresh(L("已移除")) }
        }
    }

    private func confirm(_ row:ExitController) {
        request(["action":"probe","id":row.id]) { result in
            guard let chain = result["chain"] as? [String], !chain.isEmpty else { return }
            let summary = chain.joined(separator:" → ")
            let alert = NSAlert()
            alert.messageText = L("信任「%@」的策略链？", row.displayName)
            let port = result["port"] as? Int
            var note = summary + (port.map { L("\n代理端口 ") + String($0) } ?? "")
            note += L("\n\n切换后，已有受保护会话可能暂停，需要重新打开。")
            if row.id == "lumaroute" { note += L("\n此模式仅保护 Claude 原生会话。") }
            if result["backend"] as? String == "clash" {
                note += L("\n旧 AI Route 不支持此配置。请先结束旧会话并退出旧版菜单。")
            }
            alert.informativeText = note
            alert.addButton(withTitle:L("取消"))
            alert.addButton(withTitle:current == row.id ? L("确认信任") : L("确认切换"))
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            var args:[String:Any] = ["action":"activate","id":row.id,"chain":chain]
            if let port { args["port"] = port }
            request(args) { _ in changed(); refresh(L("已启用 ") + row.displayName) }
        }
    }
}
