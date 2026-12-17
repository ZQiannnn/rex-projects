import SwiftUI

// Compile just the real update UI and installer, without launching the workspace or server.
@main @MainActor final class UpdatePreview: NSObject, NSApplicationDelegate {
    let updates = AppUpdates(defaults:UserDefaults(suiteName:"local.zqian.rex-projects.update-preview")!)
    var window: NSWindow!
    static func main() {
        let app = NSApplication.shared
        let delegate = UpdatePreview()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let icon = Bundle.main.url(forResource:"icon",withExtension:"png") {
            NSApp.applicationIconImage = NSImage(contentsOf:icon)
        }
        window = NSWindow(contentRect:NSRect(x:0,y:0,width:540,height:360),
                          styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
        window.title = "Rex Projects · 本地更新测试"
        window.appearance = NSAppearance(named:.darkAqua)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView:VStack(spacing:0) {
            VStack(alignment:.leading,spacing:12) {
                Text("点击右下角，测试更新").font(.title2.bold())
                Text("这个副本的版本号是 0.0.0。更新后将打开 GitHub 上的正式版，已安装的应用保持原样。")
                Text("正式版会读取你的本机设置和项目。").foregroundStyle(.secondary)
            }.padding(40).frame(maxWidth:.infinity,maxHeight:.infinity).background(Ink.pane)
            Divider()
            HStack {
                Text("本地测试").foregroundStyle(.secondary)
                Spacer()
                UpdateButton(updates:updates) { true }
            }.font(.system(size:12)).lineLimit(1).padding(.horizontal,9).frame(height:31).background(Ink.chrome)
        })
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        updates.schedule()
    }

    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        updates.phase == .restarting ? .terminateCancel : .terminateNow
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { true }
}
