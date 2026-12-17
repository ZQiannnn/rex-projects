import SwiftUI

private final class SettingsPanel: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "w", attachedSheet == nil {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with:event)
    }
}

@MainActor final class PreferencesWindow: NSWindowController, NSWindowDelegate {
    private var editor: ProviderEditor?

    init() {
        let window = SettingsPanel(contentRect:NSRect(x:0,y:0,width:726,height:460),
                                   styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
        window.title = L("设置")
        window.appearance = NSAppearance(named:.darkAqua)
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window:window)
        window.delegate = self
    }
    required init?(coder:NSCoder) { fatalError() }
    func present(model:Model,routes:RoutePanelState,providers:Bool = false) {
        guard let window else { return }
        if editor == nil {
            if providers {
                let store = ProviderEditor { [weak routes] in routes?.owner?.reloadNow() }
                editor = store
                window.title = L("设置 · 管理供应商")
                window.contentView = NSHostingView(rootView:ProviderPage(editor:store) { [weak self] in
                    guard let self, self.editor?.canLeave() == true else { return }
                    self.editor = nil
                    UserDefaults.standard.set(PreferencePage.ai.rawValue,forKey:"preferencesPage")
                    self.present(model:model,routes:routes)
                })
            } else if !(window.contentView is NSHostingView<Preferences>) {
                window.title = L("设置")
                window.contentView = NSHostingView(rootView:Preferences(model:model,routes:routes))
            }
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }
    func windowShouldClose(_ sender:NSWindow) -> Bool { editor?.canLeave() ?? true }
    func windowWillClose(_ notification:Notification) {
        editor = nil
        window?.contentView = nil // Cancel the host page's polling task.
    }
}

private enum PreferencePage: String, CaseIterable {
    case general = "通用", terminal = "外观与终端", ai = "AI 与出口", host = "主机与配对", keys = "快捷键"
    var symbol:String {
        switch self {
        case .general: return "gearshape"
        case .terminal: return "terminal"
        case .ai: return "point.3.connected.trianglepath.dotted"
        case .host: return "network"
        case .keys: return "keyboard"
        }
    }
}

private struct Preferences: View {
    @ObservedObject var model: Model
    @ObservedObject var routes: RoutePanelState
    @AppStorage("preferencesPage") private var page = PreferencePage.general
    @AppStorage("terminalSize") private var terminalSize = 13
    @AppStorage("projectSize") private var projectSize = 12
    @AppStorage("railWidth") private var railWidth = 264.0
    @AppStorage("codexSkipApprovals") private var codexSkipApprovals = false
    @State private var checks = [String:String]()
    @State private var launchAtLogin = false
    @State private var loginError = ""
    @State private var refresh = 0
    private let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""

    var body: some View {
        HStack(spacing:0) {
            VStack(alignment:.leading,spacing:4) {
                ForEach(PreferencePage.allCases,id:\.self) { entry in
                    Button { page = entry } label: {
                        HStack(spacing:9) {
                            Image(systemName:entry.symbol).frame(width:17).foregroundStyle(page == entry ? Ink.mint : Color.secondary)
                            Text(L(entry.rawValue))
                            Spacer()
                        }.padding(.horizontal,10).frame(height:32)
                            .background(page == entry ? Ink.mint.opacity(0.13) : .clear,in:RoundedRectangle(cornerRadius:7))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer()
                HStack(spacing:6) {
                    Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:33,height:33)
                    VStack(alignment:.leading,spacing:1) {
                        Text("Rex Projects").fontWeight(.medium)
                        Text(version).foregroundStyle(.secondary)
                    }.font(.caption)
                }.padding(4)
            }.padding(.horizontal,10).padding(.vertical,16).frame(width:164).background(Ink.rail)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    if page != .host {
                        HStack {
                            Text(L(page.rawValue)).font(.system(size:17,weight:.semibold))
                            Spacer()
                            if page == .general {
                                Picker(L("语言"), selection: Binding(
                                    get: { AppLanguage.shared.code },
                                    set: { code in
                                        AppLanguage.shared.code = code
                                        routes.owner?.languageChanged()
                                    }
                                )) {
                                    Text(verbatim: "简体中文").tag("zh-Hans")
                                    Text(verbatim: "English").tag("en")
                                }.pickerStyle(.segmented).fixedSize()
                            }
                        }
                    }
                    switch page {
                    case .general: general
                    case .terminal: appearance
                    case .ai: routeSettings
                    case .host: NetworkSettings(m:model,embedded:true)
                    case .keys: shortcuts
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(24)
            }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Ink.chrome)
        }.frame(width:726,height:460).tint(Ink.mint)
    }

    private func group<Content:View>(_ title:String,@ViewBuilder _ content:() -> Content) -> some View {
        VStack(alignment:.leading,spacing:7) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            VStack(alignment:.leading,spacing:10) { content() }
                .padding(13).frame(maxWidth:.infinity,alignment:.leading)
                .background(.white.opacity(0.045),in:RoundedRectangle(cornerRadius:9))
        }
    }
    private var general:some View {
        Group {
            if model.installingServer || !Rex.available {
                group(L("终端服务")) {
                    HStack {
                        Text(L("从 Rex 官网下载约 81 MB，仅安装终端服务。"))
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        Spacer()
                        if model.installingServer {
                            ProgressView().controlSize(.small)
                            Text(L("正在安装…")).font(.callout)
                        } else {
                            Button(L("安装终端服务")) {
                                Task {
                                    await model.installServer()
                                    refresh += 1
                                }
                            }.buttonStyle(.borderedProminent)
                        }
                    }
                    if !model.installError.isEmpty {
                        Text(model.installError).font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                    }
                }
            }
            group(L("工作区")) {
                Toggle(isOn:Binding(get:{ launchAtLogin },set:{ enabled in
                    do {
                        try LoginItem.setEnabled(enabled)
                        loginError = ""
                    } catch {
                        loginError = L("无法更新登录项") + " · " + error.localizedDescription
                    }
                    launchAtLogin = LoginItem.isEnabled()
                })) {
                    Text(L("登录时启动")).frame(maxWidth:.infinity,alignment:.leading)
                }.toggleStyle(.switch)
                    .onAppear { launchAtLogin = LoginItem.isEnabled() }
                    .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
                        launchAtLogin = LoginItem.isEnabled()
                    }
                if !loginError.isEmpty {
                    Text(loginError).font(.callout).foregroundStyle(.orange).textSelection(.enabled)
                }
                Divider()
                HStack(spacing:8) {
                    VStack(alignment:.leading,spacing:3) {
                        Text(L("本机项目"))
                        let count = model.catalog.projects.filter { $0.parent == nil }.count
                        Text(localizedCount(count, "%d 个项目", singular: "1 project") + " · " + localizedCount(model.catalog.projects.count - count, "%d 个 Worktree", singular: "1 worktree"))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L("添加文件夹…")) { model.add() }
                    Button(L("打开数据目录")) {
                        NSWorkspace.shared.open(Catalog.file.deletingLastPathComponent())
                    }
                }
            }
            group(L("本机环境")) {
                ForEach(["Rex Server","AI Route","Git · Worktree","Claude Code","Codex","Pi"],id:\.self) { name in
                    HStack {
                        Text(name == "Rex Server" ? L("终端服务") : name == "AI Route" ? L("AI 路由") : name)
                        Spacer()
                        let value = checks[name] ?? L("检查中…")
                        Text(L(value)).font(.callout).foregroundStyle(value.hasPrefix("未") ? Color.orange : Color.secondary)
                    }
                }
            }
            HStack {
                Text(L("仅检查本机组件和命令，不读取登录凭据。")).foregroundStyle(.secondary).font(.caption)
                Spacer()
                Button(L("重新检查")) { refresh += 1 }.disabled(checks.isEmpty)
            }
        }.task(id:refresh) {
            checks = [:]
            let found = await Task.detached(priority:.utility) { LocalTools.inspect() }.value
            if !Task.isCancelled { checks = found }
        }
    }

    private var appearance:some View {
        Group {
            group(L("侧栏")) {
                HStack { Text(L("项目字号")); Spacer(); Stepper("\(projectSize) pt",value:$projectSize,in:10...15) }
                HStack {
                    Text(L("侧栏宽度"))
                    Spacer()
                    Slider(value:$railWidth,in:246...420,step:1).frame(width:170)
                    Text("\(Int(railWidth)) pt").monospacedDigit().frame(width:52,alignment:.trailing)
                }
            }
            group("Ghostty") {
                HStack { Text(L("终端字号")); Spacer(); Stepper("\(terminalSize) pt",value:$terminalSize,in:8...36) }
                HStack(spacing:7) {
                    Text("❯").foregroundStyle(Ink.mint)
                    Text("cd ~/Projects")
                }.font(.custom("MapleMono-NF-CN-Regular",size:CGFloat(terminalSize))).lineLimit(1)
                    .padding(.horizontal,12).frame(maxWidth:.infinity,minHeight:60,alignment:.leading)
                    .background(Ink.pane,in:RoundedRectangle(cornerRadius:6))
            }
            HStack {
                Spacer()
                Button(L("恢复外观默认值")) {
                    terminalSize = 13
                    projectSize = 12
                    railWidth = 264
                }
            }
        }.monospacedDigit()
    }

    private var routeSettings:some View {
        Group {
            group(L("新会话的路由")) {
                if let agents = routes.snapshot["agents"] as? [String:[String:Any]] {
                    ForEach(["claude","codex"],id:\.self) { agent in
                        HStack(spacing:8) {
                            ViewThatFits(in:.horizontal) {
                                RoutePanel(state:routes).row(agent,agent.capitalized,agents[agent] ?? [:],wide:true)
                                    .fixedSize()
                                RoutePanel(state:routes).row(agent,agent.capitalized,agents[agent] ?? [:],wide:false)
                            }.lineLimit(1)
                            Spacer(minLength:0)
                            if agent == "codex" {
                                Toggle(L("跳过审批"),isOn:$codexSkipApprovals)
                                    .toggleStyle(.switch).controlSize(.small).fixedSize()
                                    .accessibilityLabel(L("Codex 跳过审批"))
                                    .help(L("仅对本机新建和恢复的交互会话生效。保留沙箱限制，权限不足时操作会失败。"))
                            }
                        }
                    }
                    HStack {
                        AgentIcon(mark:.pi)
                        Text(L("本地 Pi"))
                        Spacer()
                        Picker(L("供应商"), selection: Binding(
                            get: { routes.piSelection },
                            set: { routes.change("pi", $0) }
                        )) {
                            ForEach(routes.piChoices) { choice in
                                Text(choice.name).tag(choice.id).disabled(!choice.available)
                            }
                        }.labelsHidden().frame(maxWidth:255)
                    }
                    Text(routes.piSelection == "local"
                         ? L("沿用 Pi 的供应商和模型，不修改原有配置。")
                         : L("启动时仅同步所选供应商的模型，自动去重。用 /model 切换。"))
                        .font(.caption).foregroundStyle(.secondary)
                } else { Text(L("等待本机路由状态")).foregroundStyle(.secondary) }
                Divider()
                HStack {
                    Button(L("管理供应商…")) { routes.owner?.openProviders() }
                    Spacer()
                    Button(L("刷新额度")) { routes.owner?.reloadNow() }
                }
            }.help(L("路由选择在下次启动 Claude、Codex 或 Pi 时生效。"))
            group(L("出口保护")) {
                Toggle(L("启用出口保护"),isOn:routes.protection)
                    .toggleStyle(.switch).tint(Ink.mint)
                    .disabled(routes.changingProtection || routes.exit.protectNew == nil)
                HStack {
                    Image(systemName:"shield").foregroundStyle(routes.exit.tint)
                    Text(routes.exit.name.isEmpty ? L("本机") : routes.exit.name)
                    Spacer()
                    Text(routes.exit.state).foregroundStyle(.secondary)
                }
                if !routes.exit.chain.isEmpty {
                    Text(routes.exit.chain.joined(separator:" → ")).font(.callout).foregroundStyle(.secondary)
                }
                Button(L("管理 Clash 控制器…")) { routes.owner?.openControllers() }
            }
        }
    }

    private func key(_ title:String,_ shortcut:String) -> some View {
        HStack { Text(title); Spacer(); Text(shortcut).foregroundStyle(.secondary) }
    }
    private var shortcuts:some View {
        Group {
            group(L("当前分屏")) {
                ForEach(Launch.allCases.filter { $0 != .terminal },id:\.self) { action in
                    key(action.title,action.shortcut)
                }
            }
            group(L("工作区")) {
                key(L("工作区首页"),"⇧⌘H")
                key(L("项目视图 / Agent 视图"),"⌥⌘1   /   ⌥⌘2")
                key(L("添加项目 / 搜索项目"),"⌘O   /   ⌘P")
                key(L("新建终端 / 关闭分屏或标签"),"⌘T   /   ⌘W")
                key(L("向右分屏 / 向下分屏"),"⌘D   /   ⇧⌘D")
                key(L("上一个 / 下一个标签"),"⇧⌘←   /   ⇧⌘→")
                key(L("放大 / 缩小 / 恢复终端字号"),"⌘+   /   ⌘−   /   ⌘0")
            }
        }.font(.callout)
    }
}

private enum LocalTools {
    static func inspect() -> [String:String] {
        let fm = FileManager.default
        let paths = ["/usr/local/bin","/opt/homebrew/bin",NSHomeDirectory()+"/.local/bin","/usr/bin"]
        func locate(_ name:String) -> String? {
            paths.map { $0 + "/" + name }.first { fm.isExecutableFile(atPath:$0) }
        }
        func agent(_ name:String) -> String {
            guard let path = locate(name) else { return "未找到命令" }
            if (path as NSString).resolvingSymlinksInPath.hasSuffix(".js"), locate("node") == nil {
                return "未找到 Node.js"
            }
            return "已找到命令"
        }
        let runtime = Bundle.main.resourceURL!.appendingPathComponent("Runtime/bin/python3").path
        let hasPython = (try? Command.run(runtime,["-I","-B","-c","import ssl, sqlite3, json"])) != nil
        let git = Catalog.gitPath.flatMap { try? Command.run($0,["--version"]) } != nil
        return ["Rex Server":fm.isExecutableFile(atPath:Rex.binary) ? "可用" : "未找到服务端",
                "AI Route":hasPython ? "已内置 Python" : "未检测到内置 Python",
                "Git · Worktree":git ? "可用" : "未找到 Git",
                "Claude Code":agent("claude"), "Codex":agent("codex"), "Pi":agent("pi")]
    }
}
