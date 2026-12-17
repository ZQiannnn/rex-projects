import SwiftUI
import GhosttyTerminal

extension Notification.Name {
    static let focusRexTerminal = Notification.Name("rex.focusTerminal")
}

@MainActor private enum Renderer {
    static let controller = TerminalController(configSource:.generated("""
        font-family = Maple Mono NF CN
        font-size = 13
        background = 111418
        foreground = f3f5fa
        minimum-contrast = 4.0
        palette = 1=#ff8084
        palette = 2=#99df91
        palette = 3=#ffcf79
        palette = 4=#86baff
        palette = 5=#d3a4ff
        palette = 6=#78c4bd
        palette = 7=#e9edf4
        palette = 8=#a1adbf
        palette = 9=#ff9a9e
        palette = 10=#b1f5a8
        palette = 11=#ffe19f
        palette = 12=#a4ceff
        palette = 13=#e3c2ff
        palette = 14=#88f4eb
        palette = 15=#ffffff
        cursor-style = bar
        cursor-style-blink = true
        cursor-color = 83dcce
        selection-background = 425571
        window-padding-x = 12
        window-padding-y = 10
        copy-on-select = clipboard
        clipboard-paste-protection = true
        clipboard-read = deny
        clipboard-write = deny
        """),theme:TerminalTheme())
}

final class NativeTerminalView: AppTerminalView {
    var localTerminal = false

    override func paste(_ sender:Any?) {
        // A local CLI reads screenshots directly from the Mac pasteboard on Ctrl+V.
        // Keep text and file copies on Ghostty's protected paste path.
        let board = NSPasteboard.general
        if localTerminal, window?.firstResponder === self,
           board.availableType(from:[.string,.fileURL]) == nil,
           board.availableType(from:[.png,.tiff]) != nil {
            _ = sendKey(.init(.v,modifiers:.ctrl))
            return
        }
        super.paste(sender)
    }

    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        // Let the workspace and Edit menus resolve Command shortcuts first.
        if event.modifierFlags.contains(.command) { return false }
        return super.performKeyEquivalent(with:event)
    }
}

struct GhosttyPane: NSViewRepresentable {
    let selection: Model.Selection
    @Binding var failure: String?
    let active: Bool
    let visible: Bool
    let size: Int
    let activate: ()->Void

    func makeCoordinator() -> Coordinator { Coordinator(selection,$failure,size,activate) }
    func makeNSView(context:Context) -> NativeTerminalView {
        let c = context.coordinator
        let view = NativeTerminalView(frame:.zero)
        c.view = view
        view.delegate = c
        view.localTerminal = selection.host.isEmpty
        // Install the Rex backend before attaching the controller. Never spawn a local PTY here.
        view.configuration = TerminalSurfaceOptions(backend:.inMemory(c.session),fontSize:Float(size),
                                                    resizeThrottleMilliseconds:16)
        view.controller = Renderer.controller
        view.setAccessibilityLabel(L("Ghostty 终端"))
        return view
    }
    func updateNSView(_ view:NativeTerminalView,context:Context) {
        let c = context.coordinator
        c.activate = activate
        let focusChanged = c.active != active
        c.active = active
        if c.visible != visible {
            c.visible = visible
            view.setSurfaceVisible(visible)
        }
        if c.size != size {
            c.size = size
            _ = view.performBindingAction("set_font_size:\(size)")
        }
        if focusChanged && active { c.focus() }
    }
    static func dismantleNSView(_ view:NativeTerminalView,coordinator:Coordinator) {
        view.delegate = nil
        coordinator.stop()
    }

    @MainActor final class Coordinator: NSObject, TerminalSurfaceFocusDelegate, TerminalSurfaceClipboardConfirmationDelegate {
        let selected: Model.Selection
        let failure: Binding<String?>
        weak var view: NativeTerminalView?
        private let input = Pipe()
        private let writes = DispatchQueue(label:"rex.input")
        private var bridge: Process?
        private var tunnel: Process?
        private var folder: URL?
        var activate: ()->Void
        var active = false
        var visible: Bool?
        var size: Int
        private var starting = false
        private var stopped = false
        private var cols = 0
        private var rows = 0
        private var pendingInput = Data()
        lazy var session = InMemoryTerminalSession(write:{ [weak self] data in
            DispatchQueue.main.async { [weak self] in self?.write(data) }
        },resize:{ [weak self] viewport in
            DispatchQueue.main.async { [weak self] in self?.resize(Int(viewport.columns),Int(viewport.rows)) }
        },suppressesPixelOnlyResizes:true)

        init(_ selected:Model.Selection,_ failure:Binding<String?>,_ size:Int,_ activate:@escaping ()->Void) {
            self.activate = activate
            self.size = size
            self.selected = selected
            self.failure = failure
            super.init()
            NotificationCenter.default.addObserver(self,selector:#selector(refocus(_:)),name:.focusRexTerminal,object:nil)
            NotificationCenter.default.addObserver(self,selector:#selector(stop),name:NSApplication.willTerminateNotification,object:nil)
        }

        func terminalDidChangeFocus(_ focused:Bool) {
            guard focused else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.stopped, self.visible == true, !self.active,
                      let view = self.view, view.window?.firstResponder === view else { return }
                self.activate()
            }
        }
        func terminalDidRequestClipboardConfirmation(_ request:TerminalClipboardConfirmationRequest) {
            guard case .paste = request.kind, active, !stopped else { request.respond(allow:false); return }
            let alert = NSAlert()
            alert.messageText = L("粘贴多行文本或控制字符？")
            alert.informativeText = L("终端可能会立即执行命令。")
            alert.addButton(withTitle:L("取消"))
            alert.addButton(withTitle:L("粘贴"))
            request.respond(allow:alert.runModal() == .alertSecondButtonReturn)
        }
        @objc private func refocus(_ note:Notification) {
            if active, note.object as? String == selected.block { focus() }
        }
        func focus() {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.active, !self.stopped else { return }
                _ = self.view?.acquireProgrammaticFocus()
            }
        }
        private func resize(_ columns:Int,_ lines:Int) {
            guard !stopped, columns > 1, lines > 1, columns != cols || lines != rows else { return }
            cols = columns
            rows = lines
            if !starting {
                starting = true
                Task { do { try await connect() } catch { failed(error.localizedDescription) } }
            } else if bridge != nil { send(["cols":cols,"rows":rows]) }
        }
        private func write(_ bytes:Data) {
            guard !stopped else { return }
            if bridge == nil { pendingInput.append(bytes); return }
            send(["input":String(decoding:bytes,as:UTF8.self)])
        }
        private func send(_ message:[String:Any]) {
            guard var data = try? JSONSerialization.data(withJSONObject:message) else { return }
            data.append(10)
            let handle = input.fileHandleForWriting
            let packet = data
            writes.async { try? handle.write(contentsOf:packet) }
        }

        private func forward() async throws -> String {
            let dir = URL(fileURLWithPath:"/tmp/rxp-" + UUID().uuidString)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            folder = dir
            let socket = dir.appendingPathComponent("terminal.sock").path
            let p = Process()
            p.executableURL = URL(fileURLWithPath:Rex.binary)
            p.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("REX_") }
            p.arguments = ["-S",selected.host,"forward","new","-s",selected.session,"-L",socket + ":" + selected.socket]
            p.standardInput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            p.terminationHandler = { _ in try? FileManager.default.removeItem(at:dir) }
            try p.run()
            tunnel = p
            for _ in 0..<120 {
                if stopped || !p.isRunning { break }
                if FileManager.default.fileExists(atPath:socket) { return socket }
                try await Task.sleep(for:.milliseconds(100))
            }
            throw Problem(L("远端终端连接失败，请检查主机及 Rex 转发权限。"))
        }

        private func connect() async throws {
            guard !stopped else { return }
            let socket = selected.host.isEmpty ? selected.socket : try await forward()
            guard !stopped else { return }
            let p = Process()
            p.executableURL = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("rex-bridge")
            p.arguments = [socket,selected.session,selected.block,String(cols),String(rows)]
            let output = Pipe()
            p.standardInput = input
            p.standardOutput = output
            p.standardError = FileHandle.nullDevice
            try p.run()
            bridge = p
            if !pendingInput.isEmpty {
                write(pendingInput)
                pendingInput.removeAll()
            }
            let reader = output.fileHandleForReading
            let terminal = session
            DispatchQueue.global(qos:.userInitiated).async { [weak self] in
                defer { DispatchQueue.main.async { [weak self] in self?.failed(L("终端连接已断开")) } }
                // The initial VT frame is replay only. Don't answer old terminal queries.
                guard let snapshot = try? TerminalReplay.read(from:reader) else { return }
                terminal.receiveReplay(snapshot)
                while true {
                    let bytes = reader.availableData
                    if bytes.isEmpty { break }
                    terminal.receive(bytes)
                    if terminal.pendingOutputByteCount > 2 * 1024 * 1024 {
                        guard terminal.waitForPendingOutput() else { return }
                    }
                }
            }
        }

        private func failed(_ message:String) {
            guard !stopped else { return }
            stop()
            // Don't let a disconnected surface keep displaying IME preedit.
            if let view, let window = view.window, window.firstResponder === view {
                window.makeFirstResponder(nil)
            }
            failure.wrappedValue = message
        }
        @objc func stop() {
            guard !stopped else { return }
            stopped = true
            let handle = input.fileHandleForWriting
            writes.async { try? handle.close() }
            if let bridge, bridge.isRunning { bridge.terminate() }
            if let tunnel {
                if tunnel.isRunning { tunnel.interrupt() }
            } else if let folder { try? FileManager.default.removeItem(at:folder) }
        }
    }
}
