import AppKit
import SwiftUI

@main
@MainActor
final class ProjectsWindow: NSObject, NSWindowDelegate {
    var window: NSWindow!
    let routes = RoutePanelState()
    lazy var model = Model()

    static func main() {
        let app = NSApplication.shared
        let delegate = AgentRouteApp()
        app.delegate = delegate
        app.setActivationPolicy(CommandLine.arguments.contains("--menu-only") ? .accessory : .regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    func show() {
        if NSApp.activationPolicy() == .accessory { NSApp.setActivationPolicy(.regular) }
        if window == nil {
            let visible = NSScreen.main?.visibleFrame ?? NSRect(x:0,y:0,width:1300,height:800)
            let rect = NSRect(x:0,y:0,width:min(1360,visible.width*0.9),height:min(880,visible.height*0.87))
            window = WorkspaceWindow(contentRect:rect,styleMask:[.titled,.resizable,.closable,.miniaturizable,.fullSizeContentView],backing:.buffered,defer:false)
            window.title = "Rex Projects"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named:.darkAqua)
            let content = NSHostingView(rootView:Workspace(model:model,routes:routes))
            content.safeAreaRegions = []
            window.contentView = content
            window.setContentSize(rect.size)
            window.contentMinSize = NSSize(width:780,height:500)
            window.delegate = self
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("Workspace")
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }

    func windowWillClose(_ notification: Notification) {
        window.contentView = nil
        window = nil
    }
}

struct Workspace: View {
    @ObservedObject var model: Model
    let routes: RoutePanelState

    @AppStorage("railWidth") private var railWidth = 264.0
    @GestureState private var resizing: CGFloat = 0

    var body: some View {
        VStack(spacing:0) {
        GeometryReader { area in
          HStack(spacing:0) {
            Sidebar(m:model)
                .frame(width:max(246,min(railWidth + resizing,420,area.size.width - 465)))
                .frame(maxHeight:.infinity)
            Rectangle().fill(Ink.seam).frame(width:1)
                .overlay {
                    Color.clear.frame(width:7).contentShape(Rectangle())
                        .onHover { over in if over { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                        .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global)
                            .updating($resizing) { value,state,_ in state = value.translation.width }
                            .onEnded { value in railWidth = max(246,min(railWidth + value.translation.width,420,area.size.width - 465)) })
                }.zIndex(1)
            Group {
                if let current = model.selected {
                    TerminalPane(m:model,current:current)
                } else {
                    Start(m:model)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
          }
        }
        Rectangle().fill(Ink.seam).frame(height:1)
        RoutePanel(state:routes)
        }.ignoresSafeArea()
    }
}

private struct TerminalPane: View {
    @ObservedObject var m: Model
    let current: Model.Selection
    var session: Session? { m.snapshots[current.host]?.sessions?.first { $0.id == current.session } }
    var projects: [Project] { current.host.isEmpty ? m.catalog.projects : m.remotes[current.host]?.projects ?? [] }
    var project: Project? {
        projects.first { session?.label.hasSuffix($0.suffix) == true }
    }
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:0) {
                if let session {
                    ScrollViewReader { reader in
                        ScrollView(.horizontal,showsIndicators:false) {
                            HStack(spacing:0) {
                                ForEach(session.tabs ?? []) { t in
                                    let active = current.tab == t.id
                                    let block = active ? current.block : t.block
                                    let mark = t.agentMark(in: block)
                                    let loading = (mark == .claude || mark == .pi) && t.agentWorking(in:block)
                                    let title = t.topic(in:block) ?? t.foregroundAgent(in:block) ?? t.displayTitle
                                    TabButton(title:title,mark:mark,active:active,loading:loading) {
                                        m.open(current.host,session:session,tab:t)
                                    } close: { m.closeTab(current,session,t) }
                                    .help(title).id(t.id)
                                    .contextMenu { Button(L("重命名标签")) { m.renameTab(current.host,session,t) } }
                                }
                            }.background(HeaderControlArea())
                        }.task(id:current.tab) {
                            guard (session.tabs?.count ?? 0) > 1 else { return }
                            // Wait for the tab strip to replace the home view before scrolling.
                            await Task.yield()
                            guard !Task.isCancelled else { return }
                            reader.scrollTo(current.tab)
                        }
                    }
                    if let project {
                        Menu {
                            ForEach(Launch.allCases.filter { $0 != .pi || current.host.isEmpty },id:\.self) { action in
                                Button(action.title) { m.open(current.host,project:project,launch:action) }
                            }
                        } label: { Image(systemName:"plus") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.horizontal,10).help(L("新建标签"))
                            .frame(height:33).background(HeaderControlArea())
                    }
                } else {
                    Text(m.errors[current.host] ?? L("会话已关闭")).lineLimit(1)
                    Spacer()
                }
                Button { m.selected = nil } label: { Image(systemName:"square.grid.2x2") }
                    .help(L("工作区首页，保留会话") + "   ⇧⌘H").buttonStyle(.plain).foregroundStyle(.secondary).padding(.horizontal,14)
                    .frame(height:33).background(HeaderControlArea())
            }.frame(height:33).background(Ink.chrome)
                .contentShape(Rectangle()).pointerStyle(.link)
            HStack(spacing:6) {
                Image(systemName:project?.parent == nil ? "folder" : "arrow.triangle.branch")
                    .foregroundStyle(project.map { Ink.accent($0,in:projects) } ?? Ink.mint)
                Text(project?.name ?? session?.label ?? "Terminal").fontWeight(.regular)
                if let project {
                    Text((project.path as NSString).abbreviatingWithTildeInPath).layoutPriority(-1)
                        .foregroundStyle(.secondary).truncationMode(.middle)
                }
                Spacer()
                if !current.host.isEmpty { Label(current.host,systemImage:"network").foregroundStyle(.secondary) }
                if project != nil {
                    ForEach(Launch.allCases.filter { $0 != .pi || current.host.isEmpty },id:\.self) { item in
                        QuickLaunch(item:item) { m.quickLaunch(item) }
                    }
                }
            }.font(.system(size:12)).lineLimit(1).padding(.horizontal,15).frame(height:33).background(Ink.pane)
            Rectangle().fill(Ink.seam).frame(height:1)
            ZStack {
                Ink.pane
                ForEach(m.retained,id:\.tab) { saved in
                    let shown = saved.tab == current.tab
                    PaneGrid(m:m,current:saved,visible:shown)
                        .opacity(shown ? 1 : 0).allowsHitTesting(shown).accessibilityHidden(!shown)
                        .zIndex(shown ? 1 : 0)
                }
            }
        }
    }
}

private struct TabButton: View {
    let title:String
    let mark: AgentMark?
    let active:Bool
    let loading:Bool
    let select:()->Void
    let close:()->Void
    @State private var hover = false
    @State private var closeHover = false
    var body: some View {
        HStack(spacing:0) {
            Button(action:select) {
                HStack(spacing:8) {
                    Group {
                        if let mark { AgentIcon(mark: mark, size: 15) }
                        else { Image(systemName:"terminal").foregroundStyle(active ? Ink.mint : .secondary) }
                    }.frame(width: 16, height: 16)
                    Group {
                        if loading { AgentTitle(title:title,loading:true) }
                        else { Text(title) }
                    }.font(.system(size:11.5)).lineLimit(1)
                    Spacer(minLength:0)
                }.padding(.leading,13).frame(maxWidth:.infinity,maxHeight:.infinity)
                    .contentShape(Rectangle())
            }
            Button(action:close) {
                Image(systemName:"xmark").font(.system(size:11,weight:.medium))
                    .foregroundStyle(closeHover ? Color.white : Color.white.opacity(0.68))
                    .frame(width:22,height:22)
                    .background(.white.opacity(closeHover ? 0.18 : 0),in:RoundedRectangle(cornerRadius:5))
                    .opacity(active || hover || closeHover ? 1 : 0)
                    .frame(width:34,height:33).contentShape(Rectangle())
            }
            .onHover { closeHover = $0 }
            .accessibilityLabel(L("关闭标签")).help(L("关闭标签"))
        }.buttonStyle(.plain).frame(width:192,height:33)
            .foregroundStyle(active ? Color.white : Color.secondary)
            .background(active ? Ink.pane : hover ? Color.white.opacity(0.04) : .clear)
            .overlay(alignment:.bottom) { if active { Rectangle().fill(Ink.mint).frame(height:2).allowsHitTesting(false) } }
            .overlay(alignment:.trailing) { Rectangle().fill(Ink.seam).frame(width:1).allowsHitTesting(false) }
            .onHover { hover = $0 }
    }
}
