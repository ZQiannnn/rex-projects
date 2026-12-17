import SwiftUI

// Window events arrive before SwiftUI dispatches a button click. Track the
// actual control frames, including the scroll offset of the tab strip.
struct HeaderControlArea: NSViewRepresentable {
    final class Marker: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            (window as? WorkspaceWindow)?.headerControls.add(self)
        }
        override func hitTest(_ point:NSPoint) -> NSView? { nil }
    }
    func makeNSView(context:Context) -> Marker { Marker() }
    func updateNSView(_ view:Marker,context:Context) {}
}

final class WorkspaceWindow: NSWindow {
    fileprivate let headerControls = NSHashTable<NSView>.weakObjects()
    private var beforeZoom: NSRect?
    private var lastHeaderDown: (TimeInterval,NSPoint)?
    override func performZoom(_ sender: Any?) {
        guard !styleMask.contains(.fullScreen), let area = screen?.visibleFrame else { return }
        let full = abs(frame.width-area.width) < 3 && abs(frame.height-area.height) < 3
        if full {
            let saved = beforeZoom ?? area.insetBy(dx:area.width*0.10,dy:area.height*0.08)
            let target = area.contains(saved) ? saved : area.insetBy(dx:area.width*0.1,dy:area.height*0.08)
            setFrame(target,display:true)
            beforeZoom = nil
        } else {
            beforeZoom = frame
            setFrame(area,display:true)
        }
    }
    override func sendEvent(_ event:NSEvent) {
        if event.type == .leftMouseDown {
            let p = event.locationInWindow
            if p.y >= frame.height - 33 && p.x > 79 && !headerControls.allObjects.contains(where: {
                $0.window === self && $0.bounds.intersection($0.visibleRect).contains($0.convert(p,from:nil))
            }) {
                let last = lastHeaderDown
                lastHeaderDown = (event.timestamp,p)
                if let last, event.clickCount == 2 || (
                    event.timestamp - last.0 < NSEvent.doubleClickInterval && hypot(last.1.x-p.x,last.1.y-p.y) < 5
                ) {
                    lastHeaderDown = nil
                    performZoom(nil)
                    return
                }
            } else { lastHeaderDown = nil }
        }
        super.sendEvent(event)
    }
}

struct QuickLaunch: View {
    let item: Launch
    let open: ()->Void
    @State private var hover = false
    var body: some View {
        Button(action:open) {
            HStack(spacing:4) {
                if let mark = AgentMark(rawValue:item.rawValue.lowercased()) {
                    AgentIcon(mark:mark, size:14)
                }
                if item == .terminal { Image(systemName:"terminal") }
                else { Text(item.short).font(.system(size:12,weight:.medium,design:.monospaced)) }
            }.padding(.horizontal,5).frame(height:22)
                .background(.white.opacity(hover ? 0.14 : 0.045),in:RoundedRectangle(cornerRadius:5))
                .contentShape(Rectangle())
        }.fixedSize().buttonStyle(.plain).onHover { hover = $0 }
            .help((item == .terminal ? "" : L("在当前分屏中")) + item.title + "   " + item.shortcut).accessibilityLabel(item.title)
    }
}

extension ProjectsWindow: NSMenuItemValidation {
    func addMenus(to bar:NSMenu) {
        let menu = NSMenu(title:L("终端"))
        bar.addItem(withTitle:menu.title,action:nil,keyEquivalent:"").submenu = menu
        func add(_ title:String,_ key:String,_ command:String,_ flags:NSEvent.ModifierFlags = .command) {
            let entry = menu.addItem(withTitle:title,action:#selector(ProjectsWindow.command(_:)),keyEquivalent:key)
            entry.target = self
            entry.representedObject = command
            entry.keyEquivalentModifierMask = flags
        }
        add(L("工作区首页"),"h","home",[.command,.shift])
        add(L("项目视图"),"1","projectsView",[.option,.command])
        add(L("Agent 视图"),"2","agentsView",[.option,.command])
        add(L("搜索项目或会话"),"p","projectSearch")
        menu.addItem(.separator())
        for action in [Launch.terminal] + Launch.allCases.filter({ $0 != .terminal }) {
            add(action.title,action.key,action.short,action == .terminal ? .command :
                action.shiftedShortcut ? [.command,.option,.shift] : [.command,.option])
        }
        menu.addItem(.separator())
        add(L("关闭当前分屏或标签…"),"w","close")
        add(L("关闭工作区窗口"),"w","window",[.command,.shift])
        let left = String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        let right = String(UnicodeScalar(NSRightArrowFunctionKey)!)
        add(L("上一个标签"),left,"previous",[.command,.shift])
        add(L("下一个标签"),right,"next",[.command,.shift])
        for index in 1...9 { add(L("切换到标签 %d", index),String(index),"tab\(index)") }
        menu.addItem(.separator())
        add(L("向右分屏"),"d","right")
        add(L("向下分屏"),"d","below",[.command,.shift])
        for (direction,symbol,title) in [("left",NSLeftArrowFunctionKey,L("左")),("right",NSRightArrowFunctionKey,L("右")),("up",NSUpArrowFunctionKey,L("上")),("down",NSDownArrowFunctionKey,L("下"))] {
            add(L("聚焦%@方分屏", title),String(UnicodeScalar(symbol)!),"focus-" + direction,[.command,.option])
        }
        add(L("切换分屏放大"),"f","paneZoom",[.command,.shift])
        menu.addItem(.separator())
        add(L("放大字体"),"=","increase")
        add(L("缩小字体"),"-","decrease")
        add(L("恢复字体大小"),"0","reset")
        add(L("放大或还原窗口"),"","zoom",[])
    }

    func validateMenuItem(_ item:NSMenuItem) -> Bool {
        guard let id = item.representedObject as? String, let window, window.isKeyWindow,
              window.attachedSheet == nil else { return false }
        if id == "home" { return model.selected != nil }
        if ["projectsView","agentsView","projectSearch","close","window","zoom","increase","decrease","reset"].contains(id) { return true }
        guard let selection = model.selected, let session = model.currentSession else { return false }
        if let index = Int(id.dropFirst(3)), id.hasPrefix("tab") { return index <= (session.tabs?.count ?? 0) }
        if id == Launch.pi.short && model.selected?.host != "" { return false }
        if Launch.allCases.contains(where:{$0.short == id}) { return model.currentProject != nil }
        if id.hasPrefix("focus-") || id == "paneZoom" {
            return (session.tabs?.first { $0.id == selection.tab }?.tiles?.count ?? 0) > 1
        }
        return true
    }
    @objc func command(_ sender:NSMenuItem) {
        guard let id = sender.representedObject as? String, let window, window.attachedSheet == nil else { return }
        if id == "projectsView" || id == "agentsView" {
            UserDefaults.standard.set(id == "agentsView",forKey:"agentsView")
            return
        }
        if id == "projectSearch" { model.sidebarSearchRequest += 1; return }
        if id == "zoom" { window.performZoom(nil); return }
        if id == "home" { model.selected = nil; return }
        if id == "window" || (id == "close" && model.selected == nil) { window.performClose(nil); return }
        if ["increase","decrease","reset"].contains(id) {
            let prefs = UserDefaults.standard
            let font = prefs.object(forKey:"terminalSize") as? Int ?? 13
            let size = id == "reset" ? 13 : min(36,max(8,font + (id == "increase" ? 1 : -1)))
            prefs.set(size,forKey:"terminalSize")
            return
        }
        guard let current = model.selected, let session = model.currentSession,
              let tabs = session.tabs, let i = tabs.firstIndex(where: { $0.id == current.tab }) else { return }
        if let action = Launch.allCases.first(where:{$0.short == id}) {
            model.quickLaunch(action)
        } else if id == "close" {
            if (tabs[i].tiles?.count ?? 0) > 1 { model.closePane() }
            else { model.closeTab(current,session,tabs[i]) }
        } else if id == "right" || id == "below" {
            model.split(id)
        } else if id.hasPrefix("focus-") {
            model.moveFocus(String(id.dropFirst(6)))
        } else if id == "paneZoom" {
            model.zoomedBlock = model.zoomedBlock == current.block ? nil : current.block
        } else {
            let index: Int
            switch id {
            case "previous": index = (i + tabs.count - 1) % tabs.count
            case "next": index = (i + 1) % tabs.count
            default: index = (Int(id.dropFirst(3)) ?? 0) - 1
            }
            if tabs.indices.contains(index) { model.open(current.host,session:session,tab:tabs[index]) }
        }
    }
}
