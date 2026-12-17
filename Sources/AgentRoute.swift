import Cocoa
import UserNotifications

func backendRequest(_ args: [String], payload: [String: Any]? = nil) -> [String: Any]? {
    let task = Process()
    guard let script = Bundle.main.resourceURL?.appendingPathComponent("Route/ai-route") else { return nil }
    task.executableURL = script
    task.arguments = args
    var environment = ProcessInfo.processInfo.environment
    environment["PATH"] = NSHomeDirectory() + "/.local/bin:/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    environment["PYTHONDONTWRITEBYTECODE"] = "1"
    task.environment = environment
    let output = Pipe()
    let input = Pipe()
    task.standardOutput = output
    task.standardError = FileHandle.nullDevice
    task.standardInput = payload == nil ? FileHandle.nullDevice : input
    do {
        let encoded = try payload.map { try JSONSerialization.data(withJSONObject: $0) }
        try task.run()
        if let encoded = encoded {
            input.fileHandleForWriting.write(encoded)
            input.fileHandleForWriting.closeFile()
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return try JSONSerialization.jsonObject(with: data) as? [String: Any]
    } catch { return nil }
}

@MainActor final class AgentRouteApp: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    let projects = ProjectsWindow()
    private var item: NSStatusItem!
    private var timer: Timer?
    private var snapshot: [String: Any] = [:]
    private var checkTimer: Timer?
    private var probing = false
    private var probeAgain = false
    private var lastAlarm: String?
    private var guardEntry: NSMenuItem?
    private var topRows: [NSMenuItem] = []
    private var sessionRows: [NSMenuItem] = []
    private var clientRows: [NSMenuItem] = []
    private var pidRow: NSMenuItem?
    private var trackingMenu = false
    private var needsRebuild = false
    private var lastAction: NSMenuItem?
    private var egressConfig: [String: Any] = [:]
    private var refreshing = false
    private var refreshAgain = false
    private let menu = NSMenu()
    private var controllerWindow: ControllerWindow?
    private lazy var preferences = PreferencesWindow()

    func languageChanged() {
        preferences.window?.title = L("设置")
        controllerWindow?.window?.title = L("出口保护")
        installMainMenu()
        rebuild()
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()
        let appMenu = NSMenu()
        mainMenu.addItem(withTitle:"Rex Projects",action:nil,keyEquivalent:"").submenu = appMenu
        appMenu.addItem(withTitle:L("打开工作区"),action:#selector(showProjects),keyEquivalent:"").target = self
        appMenu.addItem(withTitle:L("设置…"),action:#selector(openSettings),keyEquivalent:",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:L("隐藏 Rex Projects"),action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        appMenu.addItem(withTitle:L("退出 Rex Projects"),action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit = NSMenuItem(title: L("编辑"), action: nil, keyEquivalent: "")
        let editMenu = NSMenu(title: L("编辑"))
        for (title, action, key) in [(L("撤销"), Selector(("undo:")), "z"), (L("剪切"), #selector(NSText.cut(_:)), "x"), (L("复制"), #selector(NSText.copy(_:)), "c"), (L("粘贴"), #selector(NSText.paste(_:)), "v"), (L("全选"), #selector(NSText.selectAll(_:)), "a")] {
            editMenu.addItem(NSMenuItem(title: title, action: action, keyEquivalent: key))
        }
        edit.submenu = editMenu
        mainMenu.addItem(edit)
        projects.addMenus(to:mainMenu)
        appMenu.insertItem(withTitle:L("出口保护…"), action:#selector(openControllers), keyEquivalent:"", at:2).target = self
        NSApp.mainMenu = mainMenu
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let url = Bundle.main.url(forResource:"AppIcon",withExtension:"icns"),
           let icon = NSImage(contentsOf:url) {
            NSApp.applicationIconImage = icon
        }
        installMainMenu()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = Brand.menuIcon
        item.button?.setAccessibilityLabel("Rex AI")
        updateStatusAlert()
        item.button?.toolTip = L("Claude / Codex / Pi · 原生订阅与 API 供应商")
        menu.delegate = self
        item.menu = menu
        projects.routes.owner = self
        projects.routes.updates.schedule()
        let workspace = !CommandLine.arguments.contains("--menu-only")
        let firstRun = workspace && !FileManager.default.fileExists(atPath:Catalog.file.path)
        if workspace {
            projects.show()
            projects.model.monitorAgents()
        } else {
            Task {
                do { try await Task.detached(priority:.utility) { try LoginItem.startServer() }.value }
                catch { NSLog("Rex Server: %@",error.localizedDescription) }
                projects.model.monitorAgents()
                projects.model.refresh(full:false)
            }
        }
        rebuild()
        tickEgress()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in Task { @MainActor in self?.refresh() } }
        if CommandLine.arguments.contains("--show-menu") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.item.button?.performClick(nil) }
        }
        if workspace && !Rex.available {
            UserDefaults.standard.set("通用",forKey:"preferencesPage")
            openSettings()
        } else if firstRun || CommandLine.arguments.contains("--show-settings") { openSettings() }
    }

    private func updateStatusAlert() {
        let alarm = projects.routes.exit.alarm
        item.button?.title = alarm ? " ⚠︎" : ""
        item.button?.imagePosition = alarm ? .imageLeading : .imageOnly
    }

    func canRestartForUpdate() -> Bool {
        guard !projects.model.installingServer, NSApp.modalWindow == nil,
              !NSApp.windows.contains(where:{ $0.attachedSheet != nil }) else { return false }
        return preferences.window.map { preferences.windowShouldClose($0) } ?? true
    }

    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        projects.routes.updates.phase == .restarting ? .terminateCancel : .terminateNow
    }

    @objc func openSettings() {
        preferences.present(model:projects.model,routes:projects.routes)
    }

    @objc func showProjects() { projects.show() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        projects.show()
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func menuWillOpen(_ menu: NSMenu) {
        trackingMenu = true
        tickEgress()
        refresh()
    }

    func menuDidClose(_ menu: NSMenu) {
        trackingMenu = false
        if needsRebuild { rebuild() }
    }

    nonisolated private func run(_ args: [String]) -> [String: Any]? {
        backendRequest(args)
    }

    private func refresh() {
        guard !refreshing else { refreshAgain = true; return }
        refreshing = true
        DispatchQueue.global(qos: .utility).async {
            let result = self.run(["status"])
            DispatchQueue.main.async {
                self.refreshing = false
                if self.refreshAgain { self.refreshAgain = false; self.refresh(); return }
                self.snapshot = result?["error"] == nil ? (result ?? [:]) : [:]
                self.projects.routes.snapshot = self.snapshot
                self.rebuild()
            }
        }
    }

    private func label(_ title: String) {
        let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        entry.isEnabled = false
        menu.addItem(entry)
    }

    private func rebuild() {
        if trackingMenu {
            needsRebuild = true
            updateEgressDisplay()
            return
        }
        needsRebuild = false
        menu.removeAllItems()
        let heading = NSMenuItem(title: L("AI 路由"), action: nil, keyEquivalent: "")
        heading.attributedTitle = NSAttributedString(string: L("AI 路由"), attributes: [.font: NSFont.boldSystemFont(ofSize: 14)])
        menu.addItem(heading)
        let show = menu.addItem(withTitle:L("打开工作区"), action:#selector(showProjects), keyEquivalent:"")
        show.target = self
        addEgressMenu()
        menu.addItem(.separator())
        label(L("切换对下次启动 cc / cl / cr / codex / pi 生效"))
        let agents = snapshot["agents"] as? [String: [String: Any]] ?? [:]
        let providers = snapshot["providers"] as? [[String: Any]] ?? []
        for (agent, name) in [("claude", "Claude"), ("codex", "Codex")] {
            let state = agents[agent] ?? [:]
            let providerName = routeProviderName(state)
            let route = state["route"] as? String == "chat" ? providerName : L("原生")
            let title = NSMenuItem(title: "\(name)  →  \(route)", action: nil, keyEquivalent: "")
            title.attributedTitle = NSAttributedString(string: title.title, attributes: [.font: NSFont.boldSystemFont(ofSize: 13)])
            title.image = AgentMark(rawValue:agent)?.image
            menu.addItem(title)
            if let reason = state["reason"] as? String, reason.contains("登录") || reason.contains("认证") {
                label(routeMessage(reason))
            }
            let windows = state["windows"] as? [[String: Any]] ?? []
            if windows.isEmpty {
                label(agent == "claude" ? L("额度：等待原生会话首次响应") : L("额度：等待官方客户端记录"))
            } else {
                let values = windows.map { row -> String in
                    let name = row["name"] as? String ?? ""
                    let left = row["remaining"] as? Double ?? 0
                    return L("%@ 剩余 %d%%", name, Int(left.rounded()))
                }
                label(values.joined(separator: "  ·  "))
                if let timestamp = state["updated_at"] as? Double, timestamp > 0 {
                    let formatter = DateFormatter()
                    formatter.dateFormat = "HH:mm"
                    let freshness = state["fresh"] as? Bool == true ? L("本地记录") : L("缓存已过期")
                    label("\(formatter.string(from: Date(timeIntervalSince1970: timestamp))) · \(freshness)")
                }
            }
            for (mode, text) in [("auto", L("自动 · 额度低时切 %@", providerName)), ("native", L("原生订阅")), ("chat", "\(providerName) · API")] {
                let choice = NSMenuItem(title: text, action: #selector(selectRoute(_:)), keyEquivalent: "")
                choice.target = self
                choice.indentationLevel = 1
                choice.representedObject = [agent, mode]
                choice.state = (state["mode"] as? String ?? "auto") == mode ? .on : .off
                menu.addItem(choice)
            }
            let providerItem = NSMenuItem(title: L("API 供应商：%@", providerName), action: nil, keyEquivalent: "")
            let providerMenu = NSMenu()
            for row in providers where !(row[agent + "_url"] as? String ?? "").isEmpty {
                let choice = NSMenuItem(title: row["name"] as? String ?? "API", action: #selector(selectProvider(_:)), keyEquivalent: "")
                choice.target = self
                choice.representedObject = [agent, row["id"] as? String ?? ""]
                choice.state = row["id"] as? String == state["provider_id"] as? String ? .on : .off
                if row["has_key"] as? Bool != true { choice.title += L("（未设置密钥）"); choice.action = nil }
                providerMenu.addItem(choice)
            }
            providerMenu.addItem(.separator())
            let manage = NSMenuItem(title: L("管理供应商…"), action: #selector(openProviders), keyEquivalent: "")
            manage.target = self
            providerMenu.addItem(manage)
            providerItem.submenu = providerMenu
            menu.addItem(providerItem)
            menu.addItem(.separator())
        }
        let pi = NSMenuItem(title:"Pi  →  " + projects.routes.piName, action:nil, keyEquivalent:"")
        pi.image = AgentMark.pi.image
        let piMenu = NSMenu()
        for provider in projects.routes.piChoices {
            let choice = piMenu.addItem(withTitle:provider.name, action:#selector(selectRoute(_:)), keyEquivalent:"")
            choice.representedObject = ["pi", provider.id]
            choice.target = self
            choice.state = provider.id == projects.routes.piSelection ? .on : .off
            if !provider.available { choice.action = nil }
        }
        piMenu.addItem(.separator())
        piMenu.addItem(withTitle:L("管理供应商…"), action:#selector(openProviders), keyEquivalent:"").target = self
        pi.submenu = piMenu
        menu.addItem(pi)
        menu.addItem(.separator())
        let threshold = snapshot["threshold"] as? Int ?? 5
        let minutes = Int((snapshot["max_age"] as? Double ?? 900) / 60)
        label(L("自动阈值：剩余 ≤ %d%% · 缓存有效 %d 分钟", threshold, minutes))
        let reload = NSMenuItem(title: L("刷新本地额度"), action: #selector(reloadNow), keyEquivalent: "r")
        reload.target = self
        menu.addItem(reload)
        let settings = NSMenuItem(title: L("设置…"), action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let config = NSMenuItem(title: L("打开路由设置文件"), action: #selector(openConfig), keyEquivalent: "")
        config.target = self
        menu.addItem(config)
        let quit = NSMenuItem(title: L("退出 Rex Projects"), action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        let tips = agents.map { key, value in "\(key): \(value["route"] as? String == "chat" ? routeProviderName(value) : L("原生"))" }.sorted().joined(separator: " · ")
        item.button?.toolTip = tips.isEmpty ? L("AI 路由") : tips
    }

    func applicationWillFinishLaunching(_ notification:Notification) {
        UNUserNotificationCenter.current().delegate = self
    }

    nonisolated func userNotificationCenter(_ center:UNUserNotificationCenter, didReceive response:UNNotificationResponse,
                                            withCompletionHandler completionHandler:@escaping () -> Void) {
        let request = response.notification.request
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              request.identifier.hasPrefix(AgentNotifications.prefix),
              let host = request.content.userInfo["host"] as? String else { completionHandler(); return }
        let id = request.identifier
        Task { @MainActor in
            projects.show()
            projects.model.openAgentNotification(host:host,id:id)
            completionHandler()
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        if notification.request.identifier.hasPrefix(AgentNotifications.prefix) { completionHandler([]); return }
        if #available(macOS 11.0, *) { completionHandler([.banner, .sound]) }
        else { completionHandler([.alert, .sound]) }
    }

    private func tickEgress() {
        guard !projects.routes.changingProtection else { return }
        guard !probing else { probeAgain = true; return }
        probing = true
        probeAgain = false
        let started = ProcessInfo.processInfo.systemUptime
        checkTimer?.invalidate()
        let legacy = !NSRunningApplication.runningApplications(withBundleIdentifier:"local.zqian.ai-route").isEmpty
        DispatchQueue.global(qos: .utility).async {
            let result = self.run(["egress", legacy ? "status" : "tick"])
            DispatchQueue.main.async {
                self.probing = false
                if self.probeAgain || self.projects.routes.changingProtection {
                    self.tickEgress()
                    return
                }
                let old = self.egressConfig
                self.egressConfig = result ?? ["error": L("无法读取保镖状态")]
                if old["controllers"] as? [[String:String]] != self.egressConfig["controllers"] as? [[String:String]] ||
                    old["protectNew"] as? Bool != self.egressConfig["protectNew"] as? Bool ||
                    old["controllerID"] as? String != self.egressConfig["controllerID"] as? String ||
                    old["backend"] as? String != self.egressConfig["backend"] as? String ||
                    old["chain"] as? [String] != self.egressConfig["chain"] as? [String] {
                    self.rebuild()
                }
                self.updateEgressDisplay()
                let busy = self.trackingMenu || (self.egressConfig["active"] as? Int ?? 0) > 0
                let interval = busy ? 1.0 : 5.0
                let elapsed = ProcessInfo.processInfo.systemUptime - started
                let timer = Timer(timeInterval: max(0.1, interval - elapsed), repeats: false) { [weak self] _ in Task { @MainActor in self?.tickEgress() } }
                RunLoop.main.add(timer, forMode: .common)
                self.checkTimer = timer
            }
        }
    }

    private var egressName: String {
        switch egressConfig["backend"] as? String {
        case "nikki": return "Nikki"
        case "clash": return egressConfig["controllerName"] as? String ?? "Clash API"
        case "clearpath": return "Clearpath"
        case "lumaroute": return "LumaRoute"
        default: return L("出口")
        }
    }

    private func updateEgressDisplay() {
        let actions = egressConfig["actions"] as? [[String: Any]] ?? []
        let count = egressConfig["active"] as? Int ?? 0
        let trusted = egressConfig["chain"] as? [String] ?? []
        let pids = egressConfig["pids"] as? [Int] ?? []
        pidRow?.title = L("受保护 PID：") + (pids.isEmpty ? L("无") : pids.map(String.init).joined(separator: L("、")))
        let client = egressConfig["client"] as? [String: Any] ?? [:]
        let protectNew = egressConfig["protectNew"] as? Bool
        let linked = !trusted.isEmpty && (protectNew == true || count > 0)
        var state = linked ? (count > 0 ? L("保护中 · ") + localizedCount(count, "%d 个会话", singular: "1 session") : L("守护待命")) : L("未启用")
        if protectNew == false && count > 0 {
            state = L("仍在保护 %d 个会话",count)
        }
        var alarm: String?
        if linked, let error = client["error"] as? String { alarm = routeMessage(error) }
        let paused = (egressConfig["paused"] as? [Int] ?? []).count
        if paused > 0 { alarm = L("已暂停 %d 个 · ", paused) + ((egressConfig["pauseReason"] as? String).map(routeMessage) ?? L("等待验证")) }
        if egressConfig["error"] != nil { alarm = L("监控状态不可用") }
        if let alarm = alarm { state = alarm + " · " + localizedCount(count, "%d 个会话", singular: "1 session") }
        let options = controllerChoices
        if projects.routes.controllers != options { projects.routes.controllers = options }
        projects.routes.setExit(name:trusted.isEmpty ? "" : egressName, state:state,
                                chain:client["chain"] as? [String] ?? [], alarm:alarm != nil,protectNew:protectNew)
        guardEntry?.title = L("出口保护 · ") + (linked ? egressName + " · " : "") + state
        updateStatusAlert()
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        func stamp(_ row: [String: Any]) -> String {
            formatter.string(from: Date(timeIntervalSince1970: row["at"] as? Double ?? 0))
        }
        let chain = client["chain"] as? [String] ?? []
        let core = client["running"] as? Bool == true ? L("运行中") : L("不可用")
        let tun = client["tun"] as? Bool == true ? L("开启") : L("关闭")
        let mode = client["mode"] as? String ?? ""
        let lines = [
            egressConfig["backend"] as? String == "clash" ? "Clash API · " + core + " · " + mode :
            egressConfig["backend"] as? String == "nikki" ? L("软路由 ") + core + " · " + (mode == "rule" ? L("规则模式") : mode) :
                L("内核 ") + core + " · TUN " + tun + " · " + (mode == "rule" ? L("规则模式") : mode),
            L("可信策略链  ") + (linked ? trusted.joined(separator: " → ") : L("待确认")),
            L("当前策略链  ") + (chain.isEmpty ? L("不可用") : chain.joined(separator: " → ")),
            (egressConfig["backend"] as? String == "lumaroute" ? L("本机 Anthropic 活跃连接  ") : L("本机 AI 活跃连接  ")) + String(client["active"] as? Int ?? 0),
            (client["error"] as? String).map(routeMessage) ?? (L("最近检查  ") + (client["at"] == nil ? L("待确认") : stamp(client)))
        ]
        for (i, entry) in clientRows.enumerated() {
            entry.title = lines[i]
            entry.isHidden = !linked
        }
        for (i, entry) in topRows.enumerated() {
            entry.title = [lines[2], lines[3], lines[4]][i]
            entry.isHidden = !linked
        }
        let events = egressConfig["events"] as? [[String: Any]] ?? []
        for (i, entry) in sessionRows.enumerated() {
            entry.isHidden = i >= events.count && i > 0
            if i < events.count {
                let e = events[i]
                entry.title = stamp(e) + "  PID " + String(e["pid"] as? Int ?? 0) + "  " + ((e["detail"] as? String).map(routeMessage) ?? "")
            } else { entry.title = L("尚无会话事件") }
        }
        lastAction?.isHidden = actions.isEmpty
        if let a = actions.first { lastAction?.title = stamp(a) + "  " + ((a["detail"] as? String).map(routeMessage) ?? "") }
        if let message = alarm, message != lastAlarm, NSRunningApplication.runningApplications(withBundleIdentifier:"local.zqian.ai-route").isEmpty {
            let clientName = egressName
            let center = UNUserNotificationCenter.current()
            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                guard granted else { return }
                let content = UNMutableNotificationContent()
                content.title = "AI Route · " + clientName + L(" 联动")
                content.body = message + L("。请在菜单中查看客户端状态。")
                content.sound = .default
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "egress-alarm", content: content, trigger: nil))
            }
        }
        lastAlarm = alarm
    }

    private var controllerChoices:[ControllerChoice] {
        (egressConfig["controllers"] as? [[String:String]] ?? []).compactMap { row in
            guard let id = row["id"], let name = row["name"] else { return nil }
            return ControllerChoice(id:id, name:id == "clearpath" ? L(name) : name, active:id == egressConfig["controllerID"] as? String)
        }
    }

    private func addEgressMenu() {
        let linked = !(egressConfig["chain"] as? [String] ?? []).isEmpty
        let entry = NSMenuItem(title: L("出口保护"), action: nil, keyEquivalent: "")
        let choices = NSMenu()
        guardEntry = entry
        if let enabled = egressConfig["protectNew"] as? Bool {
            let toggle = choices.addItem(withTitle:L("启用出口保护"),action:#selector(toggleProtection(_:)),keyEquivalent:"")
            toggle.target = self
            toggle.state = enabled ? .on : .off
        }
        if linked {
            let scope = egressConfig["backend"] as? String == "lumaroute" ? L("Claude 原生会话") : "Claude / Codex / Pi"
            choices.addItem(withTitle: L("适用范围  ") + scope, action: nil, keyEquivalent: "")
        }
        clientRows = (0..<5).map { _ in choices.addItem(withTitle: "", action: nil, keyEquivalent: "") }
        pidRow = choices.addItem(withTitle: L("受保护 PID"), action: nil, keyEquivalent: "")
        choices.addItem(.separator())
        choices.addItem(withTitle: L("最近会话事件"), action: nil, keyEquivalent: "")
        sessionRows = (0..<6).map { _ in choices.addItem(withTitle: "", action: nil, keyEquivalent: "") }
        lastAction = choices.addItem(withTitle: "", action: nil, keyEquivalent: "")
        choices.addItem(.separator())
        for option in controllerChoices where !option.active {
            let item = choices.addItem(withTitle:L("切换到 ") + option.name + "…", action:#selector(chooseController(_:)), keyEquivalent:"")
            item.target = self
            item.representedObject = option.id
        }
        choices.addItem(withTitle:L("管理 Clash 控制器…"), action:#selector(openControllers), keyEquivalent:"").target = self
        entry.submenu = choices
        menu.addItem(entry)
        topRows = (0..<3).map { _ in
            let row = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            row.indentationLevel = 1
            menu.addItem(row)
            return row
        }
        updateEgressDisplay()
    }

    private func egressMessage(_ title: String, _ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }

    @objc private func toggleProtection(_ sender:NSMenuItem) {
        setProtection(sender.state != .on)
    }

    func setProtection(_ enabled:Bool) {
        let routes = projects.routes
        guard !routes.changingProtection, let current = routes.exit.protectNew, current != enabled else { return }
        guard let chain = egressConfig["chain"] as? [String], !chain.isEmpty else {
            presentController(nil)
            return
        }
        routes.changingProtection = true
        Task {
            let result = await Task.detached(priority:.userInitiated) {
                backendRequest(["egress","protect-new",enabled ? "on" : "off"])
            }.value
            routes.changingProtection = false
            if result?["protectNew"] as? Bool == enabled {
                egressConfig["protectNew"] = enabled
                rebuild()
            } else {
                egressMessage(L("设置未保存"), (result?["error"] as? String).map(routeMessage) ?? L("请检查客户端状态。"))
            }
            tickEgress()
        }
    }

    @objc private func chooseController(_ sender:NSMenuItem) {
        presentController(sender.representedObject as? String)
    }

    @objc func openControllers() { presentController(nil) }

    func presentController(_ id:String?) {
        if controllerWindow == nil {
            controllerWindow = ControllerWindow { [weak self] in self?.tickEgress() }
        }
        controllerWindow?.present(id)
    }

    @objc func selectRoute(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2 else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = self.run(["set", pair[0], pair[1]])
            DispatchQueue.main.async {
                if result == nil || result?["error"] != nil {
                    let alert = NSAlert()
                    alert.messageText = L("设置未保存")
                    alert.informativeText = L("请检查应用内的路由后端是否可运行。")
                    alert.runModal()
                }
                self.refresh()
            }
        }
    }

    @objc func selectProvider(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2 else { return }
        let result = run(["providers", "select", pair[0], pair[1]])
        if result == nil || result?["error"] != nil {
            let alert = NSAlert()
            alert.messageText = L("供应商未切换")
            alert.informativeText = (result?["error"] as? String).map(routeMessage) ?? L("无法保存设置。")
            alert.runModal()
        }
        refresh()
    }

    @objc func openProviders() {
        preferences.present(model:projects.model,routes:projects.routes,providers:true)
    }

    @objc func reloadNow() { refresh() }
    @objc private func openConfig() {
        let file = Catalog.file.deletingLastPathComponent().appendingPathComponent("Route/config.json")
        if FileManager.default.fileExists(atPath:file.path) { NSWorkspace.shared.open(file) }
        else { NSWorkspace.shared.open(file.deletingLastPathComponent()) }
    }
    @objc private func quitApp() { NSApp.terminate(nil) }
}
