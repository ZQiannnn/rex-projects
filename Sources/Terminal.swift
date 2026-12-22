import SwiftUI
import GhosttyTerminal
import GhosttyKit

extension Notification.Name {
    static let focusRexTerminal = Notification.Name("rex.focusTerminal")
}

@MainActor private enum Renderer {
    static let paddingX: CGFloat = 12, paddingY: CGFloat = 10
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
        window-padding-x = \(Int(paddingX))
        window-padding-y = \(Int(paddingY))
        copy-on-select = clipboard
        clipboard-paste-protection = true
        clipboard-read = deny
        clipboard-write = deny
        """),theme:TerminalTheme())
}

final class NativeTerminalView: AppTerminalView {
    var localTerminal = false
    var agentRunning = false
    private var pendingAgentPress: NSEvent?
    private var selectingText = false
    private var edgeTimer: Timer?
    private var edgeDistance: CGFloat = 0
    private var edge: Int = 0
    private var drag: TerminalDrag?
    private var copiedDrag: String?
    private var dragCell: TerminalViewportCell?
    private let dragHighlight = CAShapeLayer()
    private var highlightedCells: Range<Int>?
    var images: [TerminalImages.Image] = []
    var atBottom = true
    var viewportText: (() -> String?)?
    private var consumedClick = false

    var viewport: TerminalGridMetrics? {
        didSet {
            clearHover()
            if oldValue?.columns != viewport?.columns || oldValue?.rows != viewport?.rows {
                endLocalSelection()
                clearDragCopy()
            }
        }
    }
    var projectPath: String?
    var workingDirectory: String?
    var codexLinks:[String:URL] = [:] { didSet { if oldValue != codexLinks { clearHover() } } }
    private var pendingLink: (cell:TerminalViewportCell,url:URL)?
    var hoveredURL: String?
    private var hover: (row:Int,until:TimeInterval,links:[TerminalLink])?
    private let underline = CAShapeLayer()
    private var linkModifiers: Any?
    private var columns: Int { Int(viewport?.columns ?? 0) }

    private func cell(at event:NSEvent) -> TerminalViewportCell? {
        guard event.modifierFlags.intersection([.control,.option,.shift]).isEmpty else { return nil }
        return viewportCell(at:convert(event.locationInWindow,from:nil))
    }

    private func image(at cell:TerminalViewportCell) -> TerminalImages.Image? {
        guard atBottom else { return nil }
        return images.last { $0.cells.contains(CGPoint(x:cell.column,y:cell.row)) }
    }

    private func link(at cell:TerminalViewportCell, hovering:Bool = false) -> TerminalLink? {
        let now = ProcessInfo.processInfo.systemUptime
        if hovering, let hover, hover.row == cell.row, hover.until > now {
            return hover.links.first { $0.columns.contains(cell.column) }
        }
        guard let text = viewportText?() else { return nil }
        let links = TerminalLink.links(in:text,row:cell.row,columns:columns,local:localTerminal,
                                       directory:workingDirectory ?? projectPath,labels:codexLinks)
        hover = (cell.row,now+0.15,links)
        return links.first { $0.columns.contains(cell.column) }
    }

    // A label such as "!74" has no address in the visible text. Ask Ghostty
    // synchronously for the hyperlink at this cell. Shift bypasses mouse
    // reporting only for this hit test. No synthetic click goes to the CLI.
    private func nativeLink(at point:CGPoint) -> URL? {
        let mods:TerminalInputModifiers = isMouseCaptured ? [.shift,.super_] : .super_
        hoveredURL = nil
        // Force a cell transition if Command was pressed after hovering.
        sendMousePos(x:-1,y:-1,modifiers:mods)
        // End the probe immediately. Leaving Ghostty in its Command-hover
        // state changes an already underlined OSC 8 label to a double line.
        defer { sendMousePos(x:-1,y:-1,modifiers:mods) }
        sendMousePos(x:point.x,y:bounds.height-point.y,modifiers:mods)
        guard let raw = hoveredURL else { return nil }
        return TerminalLink.target(raw,local:localTerminal,directory:workingDirectory ?? projectPath)
    }

    private func target(at cell:TerminalViewportCell,event:NSEvent) -> URL? {
        nativeLink(at:convert(event.locationInWindow,from:nil)) ?? link(at:cell)?.url
    }

    // Ghostty uses top-left coordinates in points. A wrapped link's offsets
    // are relative to the hit row and can extend past either edge.
    private func segments(_ link:TerminalLink,row:Int) -> [CGRect] {
        guard let viewport, columns > 0, viewport.cellWidthPixels > 0, viewport.cellHeightPixels > 0 else { return [] }
        let scale = window?.backingScaleFactor ?? 1
        let w = CGFloat(viewport.cellWidthPixels)/scale, h = CGFloat(viewport.cellHeightPixels)/scale
        return link.segments(row:row,columns:columns,rows:Int(viewport.rows)).map { line in
            CGRect(x:Renderer.paddingX+CGFloat(line.columns.lowerBound)*w,y:Renderer.paddingY+CGFloat(line.row)*h,
                   width:CGFloat(line.columns.count)*w,height:h)
        }
    }

    private func endLinkHover() {
        if let linkModifiers {
            NSEvent.removeMonitor(linkModifiers)
            self.linkModifiers = nil
            if NSCursor.current == .pointingHand { NSCursor.iBeam.set() }
        }
        underline.removeFromSuperlayer()
    }

    func clearHover() {
        hover = nil
        endLinkHover()
    }

    private func linkCursor(_ flags:NSEvent.ModifierFlags) {
        (flags.contains(.command) ? NSCursor.pointingHand : .iBeam).set()
    }

    private func updateHover(at cell:TerminalViewportCell?,flags:NSEvent.ModifierFlags) {
        guard let cell else { clearHover(); NSCursor.iBeam.set(); return }
        if image(at:cell) != nil {
            clearHover()
            NSCursor.zoomIn.set()
        } else if let link = link(at:cell,hovering:true) {
            let path = CGMutablePath()
            for rect in segments(link,row:cell.row) {
                path.addRect(CGRect(x:rect.minX,y:bounds.height-rect.maxY+1,width:rect.width,height:1))
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            underline.frame = bounds
            underline.fillColor = NSColor(Ink.mint).cgColor
            underline.path = path
            if underline.superlayer !== layer { layer?.addSublayer(underline) }
            CATransaction.commit()
            // Only the pane under the pointer should react to Command, even
            // when another pane has keyboard focus. Never consume the event.
            if linkModifiers == nil {
                linkModifiers = NSEvent.addLocalMonitorForEvents(matching:.flagsChanged) { [weak self] event in
                    if let self, let window = self.window, window.isKeyWindow, window.attachedSheet == nil,
                       self.visibleRect.contains(self.convert(window.mouseLocationOutsideOfEventStream,from:nil)) {
                        self.linkCursor(event.modifierFlags)
                    }
                    return event
                }
            }
            linkCursor(flags)
        } else {
            endLinkHover()
            if NSCursor.current == .zoomIn || NSCursor.current == .pointingHand { NSCursor.iBeam.set() }
        }
    }

    override func mouseMoved(with event:NSEvent) {
        super.mouseMoved(with:event)
        guard event.type == .mouseMoved else { return }
        updateHover(at:cell(at:event),flags:event.modifierFlags)
        if event.modifierFlags.contains(.command), linkModifiers == nil, cell(at:event) != nil,
           NSCursor.current != .zoomIn {
            let target = nativeLink(at:convert(event.locationInWindow,from:nil))
            (target == nil ? NSCursor.iBeam : .pointingHand).set()
        }
    }

    override func flagsChanged(with event:NSEvent) {
        super.flagsChanged(with:event)
        guard linkModifiers == nil, let window, window.attachedSheet == nil else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream,from:nil)
        guard visibleRect.contains(point) else { return }
        if event.modifierFlags.contains(.command) {
            if NSCursor.current != .zoomIn {
                (nativeLink(at:point) == nil ? NSCursor.iBeam : .pointingHand).set()
            }
        } else if NSCursor.current == .pointingHand { NSCursor.iBeam.set() }
    }

    override func viewWillMove(toWindow newWindow:NSWindow?) {
        pendingAgentPress = nil
        endLocalSelection()
        clearDragCopy()
        clearHover()
        super.viewWillMove(toWindow:newWindow)
    }

    override func mouseExited(with event:NSEvent) {
        clearHover()
        super.mouseExited(with:event)
    }

    override func scrollWheel(with event:NSEvent) {
        clearHover()
        if !selectingText { clearDragCopy() }
        if selectingText, isMouseCaptured, event.scrollingDeltaY != 0,
           prepareScroll(event.scrollingDeltaY > 0 ? 1 : -1),
           performBindingAction("toggle_mouse_reporting") {
            defer { _ = performBindingAction("toggle_mouse_reporting") }
            super.scrollWheel(with:event)
            return
        }
        super.scrollWheel(with:event)
    }

    private func select(_ link:TerminalLink,at cell:TerminalViewportCell) -> Bool {
        let rects = segments(link,row:cell.row)
        guard !isMouseCaptured, let first = rects.first, let last = rects.last else { return false }
        // Start at the far end so the first click doesn't turn the native
        // selection drag into Ghostty's word selection.
        var start = CGPoint(x:first.minX+1,y:first.midY)
        var end = CGPoint(x:last.maxX-1,y:last.midY)
        if cell.column-link.columns.lowerBound < link.columns.count/2 { swap(&start,&end) }
        sendMousePos(x:start.x,y:start.y)
        _ = sendMouseButton(state:GHOSTTY_MOUSE_PRESS,button:GHOSTTY_MOUSE_LEFT)
        sendMousePos(x:end.x,y:end.y)
        _ = sendMouseButton(state:GHOSTTY_MOUSE_RELEASE,button:GHOSTTY_MOUSE_LEFT)
        return true
    }

    // Suspend mouse reporting on this surface only for the gesture. Synthesizing
    // Shift here would extend an earlier selection instead of starting a new one.
    private func beginLocalSelection() -> Bool {
        guard performBindingAction("toggle_mouse_reporting") else { return false }
        selectingText = true
        return true
    }

    func endLocalSelection() {
        stopEdgeScroll()
        drag = nil
        dragCell = nil
        if copiedDrag == nil { clearDragCopy() }
        guard selectingText else { return }
        selectingText = false
        _ = performBindingAction("toggle_mouse_reporting")
    }

    private func stopEdgeScroll() {
        edgeTimer?.invalidate()
        edgeTimer = nil
    }

    func clearDragCopy() {
        copiedDrag = nil
        highlightedCells = nil
        dragHighlight.removeFromSuperlayer()
    }

    // Keep a single, stable highlight across full-screen agent redraws.
    private func highlightDrag() {
        guard let viewport, columns > 0, let cell = dragCell,
              let cells = drag?.visibleCells(row:cell.row,column:cell.column,columns:columns) else {
            highlightedCells = nil
            dragHighlight.removeFromSuperlayer()
            return
        }
        guard cells != highlightedCells || dragHighlight.frame != bounds else { return }
        highlightedCells = cells
        let scale = window?.backingScaleFactor ?? 1
        let w = CGFloat(viewport.cellWidthPixels)/scale, h = CGFloat(viewport.cellHeightPixels)/scale
        let path = CGMutablePath()
        for row in cells.lowerBound/columns...(cells.upperBound-1)/columns {
            let start = max(0,cells.lowerBound-row*columns)
            let end = min(columns,cells.upperBound-row*columns)
            path.addRect(CGRect(x:Renderer.paddingX+CGFloat(start)*w,
                                y:bounds.height-Renderer.paddingY-CGFloat(row+1)*h,
                                width:CGFloat(end-start)*w,height:h))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dragHighlight.frame = bounds
        dragHighlight.path = path
        dragHighlight.fillColor = NSColor(red:0.55,green:0.68,blue:0.84,alpha:0.38).cgColor
        if dragHighlight.superlayer == nil { layer?.addSublayer(dragHighlight) }
        CATransaction.commit()
    }

    private func prepareScroll(_ direction:Int) -> Bool {
        guard let screen = viewportText?() else { return false }
        if drag == nil {
            guard let cell = dragCell, let metrics = viewport, let selection = selectionRegion else { return false }
            let anchor = direction > 0 ? selection.bottomRight : selection.topLeft
            drag = TerminalDrag(screen:screen,row:anchor.row,column:anchor.column)
            // End the native drag while reporting is still suspended. Otherwise
            // each pointer movement recreates the selection erased by the wheel.
            _ = sendMouseButton(state:GHOSTTY_MOUSE_RELEASE,button:GHOSTTY_MOUSE_LEFT)
            _ = performBindingAction("clear_selection")
            // Ghostty ignores wheel events outside the grid once the button is up.
            let scale = window?.backingScaleFactor ?? 1
            sendMousePos(x:Renderer.paddingX+(CGFloat(cell.column)+0.5)*CGFloat(metrics.cellWidthPixels)/scale,
                         y:Renderer.paddingY+(CGFloat(cell.row)+0.5)*CGFloat(metrics.cellHeightPixels)/scale)
        } else {
            drag?.update(screen,upwards:edge > 0)
        }
        highlightDrag()
        edge = direction
        return true
    }

    private func trackEdge(_ event:NSEvent) {
        let point = convert(event.locationInWindow,from:nil)
        let direction = point.y >= bounds.maxY-12 ? 1 : point.y <= bounds.minY+12 ? -1 : 0
        if direction == 0 { stopEdgeScroll(); return }
        edgeDistance = max(0,point.y-bounds.maxY,bounds.minY-point.y)
        if direction == edge, edgeTimer != nil { return }
        stopEdgeScroll()
        // Keep brief edge touches native until the first actual wheel step.
        if drag != nil { _ = prepareScroll(direction) }
        edge = direction
        scheduleEdgeScroll(direction,since:ProcessInfo.processInfo.systemUptime)
    }

    private func scheduleEdgeScroll(_ direction:Int,since start:TimeInterval) {
        let held = ProcessInfo.processInfo.systemUptime-start
        let interval = TerminalDrag.scrollInterval(held:held,outside:edgeDistance)
        let timer = Timer(timeInterval:interval,repeats:false) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.edgeTimer === timer else { return }
                guard self.selectingText, self.window?.isKeyWindow == true,
                      self.isMouseCaptured, self.agentRunning,
                      let metrics = self.viewport else {
                    self.endLocalSelection()
                    return
                }
                guard NSEvent.pressedMouseButtons & 1 != 0 else {
                    // mouseUp may already be queued. It still needs the original anchor.
                    self.stopEdgeScroll()
                    return
                }
                self.scheduleEdgeScroll(direction,since:start)
                guard self.prepareScroll(direction) else { return }
                // Let the agent handle one wheel step, keeping the left drag local.
                guard self.performBindingAction("toggle_mouse_reporting") else { return }
                self.sendMouseScroll(x:0,y:Double(direction)*Double(metrics.cellHeightPixels))
                _ = self.performBindingAction("toggle_mouse_reporting")
            }
        }
        edgeTimer = timer
        RunLoop.main.add(timer,forMode:.common)
    }

    override func copySelectedTextToPasteboard() -> Bool {
        guard let copiedDrag else { return super.copySelectedTextToPasteboard() }
        let board = NSPasteboard.general
        board.clearContents()
        return board.setString(copiedDrag,forType:.string)
    }

    override func selectAll(_ sender:Any?) {
        clearDragCopy()
        super.selectAll(sender)
    }

    override func keyDown(with event:NSEvent) {
        clearDragCopy()
        super.keyDown(with:event)
    }

    override func mouseDown(with event:NSEvent) {
        clearDragCopy()
        clearHover()
        pendingAgentPress = nil
        endLocalSelection()
        pendingLink = nil
        consumedClick = false
        if let window, let cell = cell(at:event) {
            let command = event.modifierFlags.contains(.command)
            if !command, let hit = image(at:cell) {
                let path = localTerminal ? viewportText?().flatMap { hit.originalPath(in:$0) } : nil
                if ImagePreview.present(hit.png,originalPath:path,in:window) {
                    consumedClick = true
                    return
                }
            } else if !command, event.clickCount == 1, !codexLinks.isEmpty,
                      let label = link(at:cell), label.isCodexLabel {
                pendingLink = (cell,label.url)
                return
            } else if command, event.clickCount == 1, let url = target(at:cell,event:event) {
                pendingLink = (cell,url)
                return
            } else if !command, event.clickCount == 2, let link = link(at:cell), select(link,at:cell) {
                consumedClick = true
                return
            }
        }
        if localTerminal, agentRunning, isMouseCaptured,
           event.modifierFlags.isDisjoint(with:[.command,.control,.option,.shift]) {
            window?.makeFirstResponder(self)
            if event.clickCount >= 2, beginLocalSelection() {
                if event.clickCount == 2 {
                    // The first click went to the agent. Ghostty counts its own presses.
                    super.mouseDown(with:event)
                    super.mouseUp(with:event)
                }
                super.mouseDown(with:event)
                return
            }
            // Wait for a drag so a plain click still reaches the agent exactly once.
            pendingAgentPress = event
            return
        }
        super.mouseDown(with:event)
    }

    override func mouseDragged(with event:NSEvent) {
        if let press = pendingAgentPress {
            let start = press.locationInWindow, point = event.locationInWindow
            guard hypot(start.x-point.x,start.y-point.y) >= 3 else { return }
            pendingAgentPress = nil
            _ = beginLocalSelection()
            super.mouseDown(with:press)
        }
        if pendingLink != nil { pendingLink = nil; consumedClick = true }
        if !consumedClick, drag == nil { super.mouseDragged(with:event) }
        if selectingText {
            dragCell = viewportCell(at:convert(event.locationInWindow,from:nil)) ?? dragCell
            trackEdge(event)
            if drag != nil { highlightDrag() }
        }
    }

    override func mouseUp(with event:NSEvent) {
        if selectingText {
            dragCell = viewportCell(at:convert(event.locationInWindow,from:nil)) ?? dragCell
            if drag != nil, let screen = viewportText?(), let cell = dragCell {
                drag?.update(screen,upwards:edge > 0)
                copiedDrag = drag?.text(row:cell.row,column:cell.column)
            }
            if drag == nil { super.mouseUp(with:event) }
            else { highlightDrag() }
            endLocalSelection()
            if copiedDrag != nil { _ = copySelectedTextToPasteboard() }
            return
        }
        if let press = pendingAgentPress {
            pendingAgentPress = nil
            super.mouseDown(with:press)
        }
        if consumedClick { consumedClick = false; return }
        if let pendingLink {
            self.pendingLink = nil
            if let window, let cell = cell(at:event), cell == pendingLink.cell, target(at:cell,event:event) == pendingLink.url {
                TerminalPreview.open(pendingLink.url,in:window)
            }
            return
        }
        super.mouseUp(with:event)
    }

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
    let agentRunning: Bool
    let labels:[String:URL]
    let projectPath: String?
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
        view.viewportText = { [weak c] in c?.session.readViewportText() }
        // Install the Rex backend before attaching the controller. Never spawn a local PTY here.
        view.configuration = TerminalSurfaceOptions(backend:.inMemory(c.session),fontSize:Float(size),
                                                    resizeThrottleMilliseconds:16)
        view.controller = Renderer.controller
        view.setAccessibilityLabel(L("Ghostty 终端"))
        return view
    }
    func updateNSView(_ view:NativeTerminalView,context:Context) {
        let c = context.coordinator
        view.agentRunning = agentRunning
        view.projectPath = projectPath
        view.codexLinks = labels
        c.activate = activate
        let focusChanged = c.active != active
        c.active = active
        if c.visible != visible {
            if !visible { view.endLocalSelection(); view.clearDragCopy(); view.clearHover() }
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

    @MainActor final class Coordinator: NSObject, TerminalSurfaceFocusDelegate, TerminalSurfaceClipboardConfirmationDelegate, TerminalSurfaceScrollbarDelegate,
        TerminalSurfacePwdDelegate, TerminalSurfaceOpenURLHandlingDelegate, TerminalSurfaceGridResizeDelegate,
        TerminalSurfaceHoverLinkDelegate {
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

        func terminalDidResize(_ size:TerminalGridMetrics) {
            view?.viewport = size
        }

        init(_ selected:Model.Selection,_ failure:Binding<String?>,_ size:Int,_ activate:@escaping ()->Void) {
            self.activate = activate
            self.size = size
            self.selected = selected
            self.failure = failure
            super.init()
            NotificationCenter.default.addObserver(self,selector:#selector(refocus(_:)),name:.focusRexTerminal,object:nil)
            NotificationCenter.default.addObserver(self,selector:#selector(stop),name:NSApplication.willTerminateNotification,object:nil)
        }

        func terminalDidChangeWorkingDirectory(_ path:String) {
            view?.workingDirectory = path.hasPrefix("/") ? path : nil
        }

        func terminalDidUpdateHoverLink(_ url:String?) {
            view?.hoveredURL = url
        }

        func terminalShouldHandleOpenURL(_ url:String,kind:TerminalOpenURLKind) -> Bool {
            if let view, let window = view.window,
               let target = TerminalLink.target(url,local:view.localTerminal,directory:nil) {
                DispatchQueue.main.async { TerminalPreview.open(target,in:window) }
            }
            return true
        }

        func terminalDidUpdateScrollbar(_ scrollbar:TerminalScrollbar) {
            view?.clearHover()
            view?.atBottom = scrollbar.total <= scrollbar.len || scrollbar.offset >= scrollbar.total - scrollbar.len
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
            view?.images = []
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
            p.environment?.merge(TailnetRoutes.shared.environment(selected.host)) { _,new in new }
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
                var images = TerminalImages()
                terminal.receiveReplay(snapshot)
                while true {
                    let bytes = reader.availableData
                    if bytes.isEmpty { break }
                    terminal.receive(bytes)
                    if let current = images.consume(bytes) {
                        DispatchQueue.main.async { [weak self] in self?.view?.images = current }
                    }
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
