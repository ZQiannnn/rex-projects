import SwiftUI
import CoreImage

struct NetworkSettings: View {
    @ObservedObject var m: Model
    var embedded = false
    @Environment(\.dismiss) private var dismiss
    @AppStorage("tailName") private var hostname = ""
    @AppStorage("tailEnabled") private var enabled = false
    @State private var status: NetworkNode?
    @State private var remote = ""
    @State private var endpoint = ""
    @State private var added = ""
    @State private var error = ""
    @State private var busy = false
    @State private var checkFailed = false
    @State private var revision = 0
    @State private var waitingForLogin = false
    @State private var confirmOff = false

    private var state: String {
        if checkFailed { return L("查询失败") }
        if status?.pairingAddress != nil { return L("已连接") }
        if status?.needsHTTPSCertificates == true { return L("需开启 HTTPS 证书") }
        if status?.error != nil { return L("连接失败") }
        if status?.awaitingHTTPS == true { return L("等待 HTTPS 地址") }
        let map = ["disabled":L("未开启"),"needs_login":L("等待登录"),"needs_machine_approval":L("等待管理员批准"),
                   "starting":L("启动中")]
        return map[status?.state ?? ""] ?? L("正在检查")
    }

    private var guidance:String {
        if checkFailed { return L("暂时无法查询本机 Rex Server，正在自动重试。") }
        if status?.awaitingHTTPS == true {
            return L("已加入 Tailscale，正在为本机申请 HTTPS 证书。首次签发可能需要约 1 分钟，完成后会自动显示配对二维码，无需重新登录。")
        }
        switch status?.state {
        case "needs_login": return L("请在浏览器中登录 Tailscale。手机端 Rex 也要登录同一账号，完成后即可扫码配对。")
        case "needs_machine_approval": return L("请让管理员在 Tailscale 控制台的 Machines 页面批准这台 Mac。批准后会自动继续连接。")
        case "disabled":
            return L("点击「开启并登录」，在浏览器中登录 Tailscale。连接成功后，用 iPhone 上的 Rex 扫码，或把本机地址复制到另一台 Mac。")
        case "running" where status?.allow_tailnet_members == true:
            return L("当前允许符合访问规则的其他 Tailscale 网络成员连接此 Mac。")
        case "running": return L("仅登录同一 Tailscale 账号的设备可连接。Rex Server 重启后会自动恢复连接。")
        default: return ""
        }
    }

    @ViewBuilder private var connectionHelp:some View {
        if !checkFailed, status?.needsHTTPSCertificates == true {
            VStack(alignment:.leading,spacing:8) {
                Label(L("Tailscale 尚未允许签发 HTTPS 证书"),systemImage:"exclamationmark.triangle")
                    .fontWeight(.medium).foregroundStyle(.orange)
                Text(L("在 DNS 设置中确认 MagicDNS 已开启，再到 HTTPS Certificates 点击 Enable HTTPS。确认后回到这里，再点一次「开启并登录」。"))
                    .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Link(destination:URL(string:"https://login.tailscale.com/admin/dns")!) {
                    Label(L("打开 Tailscale DNS 设置"),systemImage:"arrow.up.right.square")
                }.foregroundStyle(Ink.mint)
            }.font(.callout).padding(12).frame(maxWidth:.infinity,alignment:.leading)
                .background(.white.opacity(0.045),in:RoundedRectangle(cornerRadius:8))
        } else if let problem = status?.error, !checkFailed {
            Text(problem).font(.callout).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
        } else if !guidance.isEmpty {
            Text(guidance).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Label(L("主机与 Tailscale"),systemImage:"network").font(.title3.bold())
                Spacer()
                HStack(spacing:6) {
                    if checkFailed || status?.error != nil {
                        Circle().fill(.orange).frame(width:7,height:7)
                    } else if status == nil || status?.state == "starting" || status?.awaitingHTTPS == true {
                        ProgressView().progressViewStyle(.circular).controlSize(.small)
                            .frame(width:14,height:14).accessibilityHidden(true)
                    } else {
                        Circle().fill(status?.pairingAddress != nil ? Ink.mint : .secondary).frame(width:7,height:7)
                    }
                    Text(state).font(.callout).foregroundStyle(.secondary)
                }.fixedSize()
            }
            Divider()
            HStack {
                Text(L("本机名称")).frame(width:72,alignment:.leading)
                TextField("rex-mac",text:$hostname).disabled(status?.state != "disabled")
                if status?.state == "disabled" {
                    Button(L("开启并登录")) { apply(["on","--hostname",hostname]) }
                        .disabled(!NetworkNode.validName(hostname))
                } else if status != nil {
                    if status?.state == "needs_login" {
                        Button(L("浏览器登录")) {
                            if let url = status?.login { NSWorkspace.shared.open(url) }
                            else { apply(["login"]) }
                        }
                    }
                    Button(L("关闭连接")) { confirmOff = true }
                }
            }.disabled(busy)
            connectionHelp
            if let address = status?.pairingAddress {
                HStack(spacing:16) {
                    if let image = qr(address) { Image(nsImage:image).interpolation(.none).resizable().frame(width:112,height:112).padding(8).background(.white,in:RoundedRectangle(cornerRadius:8)) }
                    VStack(alignment:.leading,spacing:8) {
                        Text(L("手机配对")).fontWeight(.medium)
                        Text(L("在 iPhone 的 Rex 里选择 Add Host 扫码，或复制地址到另一台 Mac。")).foregroundStyle(.secondary)
                        Text(address).font(.system(.callout,design:.monospaced)).textSelection(.enabled)
                        Button(L("复制地址")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(address,forType:.string)
                        }
                    }
                }
            }
            Divider()
            Text(L("添加另一台 Mac")).fontWeight(.semibold)
            HStack {
                TextField(L("主机名，如 mac-pro"),text:$remote).frame(width:145)
                TextField("https://mac-pro.…ts.net",text:$endpoint)
                Button(L("添加并连接")) { add() }
                    .disabled(busy || !NetworkNode.validName(remote) || !NetworkNode.validEndpoint(endpoint.trimmingCharacters(in:.whitespacesAndNewlines)))
            }
            Text(L("两台 Mac 用同一账号登录内置 Tailscale，粘贴对方的 HTTPS 地址即可。"))
                .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal:false,vertical:true)
            if !error.isEmpty { Text(error).foregroundStyle(.orange).lineLimit(3) }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                if embedded {
                    if !added.isEmpty { Text(added).foregroundStyle(Ink.mint) }
                } else {
                    Button(L("完成")) { dismiss() }.keyboardShortcut(.defaultAction).disabled(busy)
                }
            }
        }.padding(embedded ? 0 : 22).frame(width:embedded ? nil : 550)
        .onAppear {
            if hostname.isEmpty {
                let name = "rex-" + (Host.current().name ?? "mac").components(separatedBy:".")[0].lowercased()
                hostname = NetworkNode.validName(name) ? name : "rex-mac"
            }
        }.task {
            while !Task.isCancelled {
                if !busy { await refresh() }
                try? await Task.sleep(for:.seconds(2))
            }
        }.alert(L("关闭内置 Tailscale？"),isPresented:$confirmOff) {
            Button(L("取消"),role:.cancel) {}
            Button(L("关闭连接"),role:.destructive) { apply(["off"]) }
        } message: { Text(L("其他设备将断开，本机终端、会话和登录信息会保留。")) }
    }

    private func qr(_ value:String) -> NSImage? {
        guard let filter = CIFilter(name:"CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(value.utf8),forKey:"inputMessage")
        guard let image = filter.outputImage?.transformed(by:CGAffineTransform(scaleX:6,y:6)),
              let cg = CIContext().createCGImage(image,from:image.extent) else { return nil }
        return NSImage(cgImage:cg,size:image.extent.size)
    }
    private func display(_ node:NetworkNode) {
        checkFailed = false
        status = node
        if waitingForLogin, let url = node.login {
            waitingForLogin = false
            NSWorkspace.shared.open(url)
        }
        if node.state == "running" || node.state == "disabled" { waitingForLogin = false }
    }
    private func refresh() async {
        let seen = revision
        do {
            let result = try await Task.detached { try Rex().network() }.value
            guard !Task.isCancelled, seen == revision else { return }
            display(result)
        } catch {
            guard !Task.isCancelled, seen == revision else { return }
            status = nil
            checkFailed = true
        }
    }
    private func apply(_ action:[String]) {
        guard !busy else { return }
        busy = true
        revision += 1
        error = ""
        Task {
            defer { busy = false }
            do {
                let result = try await Task.detached { try Rex().network(action) }.value
                if action[0] != "login" {
                    enabled = action[0] == "on" && result.state != "disabled"
                }
                waitingForLogin = action[0] != "off"
                display(result)
                m.refresh(full:false)
            } catch { self.error = L("Tailscale 操作失败，请检查本机 Server 和网络。") }
        }
    }
    private func add() {
        let name = remote, address = endpoint.trimmingCharacters(in:.whitespacesAndNewlines)
        added = ""
        busy = true
        error = ""
        Task {
            defer { busy = false }
            do {
                try await Task.detached { try Rex().addHost(name,address) }.value
                if !m.connected.contains(name) { m.toggleHost(name) } else { m.refresh(full:true) }
                if embedded {
                    added = L("已添加 ") + name
                    remote = ""
                    endpoint = ""
                } else { dismiss() }
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct HostEditor: View {
    @ObservedObject var m:Model
    let original:Rex.SavedHost
    @Environment(\.dismiss) private var dismiss
    @State private var name:String
    @State private var address:String
    @State private var saving = false
    @State private var error = ""

    init(m:Model,original:Rex.SavedHost) {
        self.m = m
        self.original = original
        _name = State(initialValue:original.label)
        _address = State(initialValue:original.editableAddress ?? "")
    }

    var body:some View {
        let label = name.trimmingCharacters(in:.whitespacesAndNewlines)
        let url = address.trimmingCharacters(in:.whitespacesAndNewlines)
        let changed = original.editableAddress != nil && url != original.editableAddress
        VStack(alignment:.leading,spacing:16) {
            Label(L("编辑主机"),systemImage:"network").font(.headline)
            Grid(alignment:.leading,horizontalSpacing:15,verticalSpacing:12) {
                GridRow {
                    Text(L("主机名称"))
                    TextField("mac-pro",text:$name)
                }
                if original.editableAddress != nil {
                    GridRow {
                        Text(L("HTTPS 地址"))
                        TextField("https://mac-pro.…ts.net",text:$address)
                    }
                }
            }.disabled(saving)
            if !error.isEmpty { Text(error).font(.callout).foregroundStyle(.orange) }
            HStack {
                if saving { ProgressView().controlSize(.small) }
                Spacer()
                Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction).disabled(saving)
                Button(L("保存")) {
                    saving = true
                    Task {
                        do {
                            try await m.changeHost(original.label,to:label,address:changed ? url : nil)
                            dismiss()
                        } catch { self.error = error.localizedDescription; saving = false }
                    }
                }.keyboardShortcut(.defaultAction)
                    .disabled(saving || m.busy || !NetworkNode.validName(label) ||
                              (!changed && label == original.label) || (changed && !NetworkNode.validEndpoint(url)))
            }
        }.padding(22).frame(width:450).interactiveDismissDisabled(saving)
    }
}
