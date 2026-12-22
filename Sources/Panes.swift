import SwiftUI

extension Model {
    var currentSession: Session? {
        guard let selected else { return nil }
        return snapshots[selected.host]?.sessions?.first { $0.id == selected.session }
    }
    var currentProject: Project? {
        guard let host = selected?.host, let session = currentSession else { return nil }
        let projects = host.isEmpty ? catalog.projects : remotes[host]?.projects ?? []
        return projects.first { session.label.hasSuffix($0.suffix) }
    }
    private func updatePane(_ operation:[String]) {
        guard let old = selected, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let (snapshot,active) = try await Task.detached {
                    let rex = Rex(old.host)
                    try rex.run(operation)
                    let next = try rex.snapshot()
                    let (_,_,block) = try next.terminal(.init(session:old.session,window:old.tab))
                    return (next,block)
                }.value
                guard old == selected else { return }
                snapshots[old.host] = snapshot
                zoomedBlock = nil
                selected = old.withBlock(active)
            } catch { notice = error.localizedDescription }
        }
    }
    func split(_ direction:String) {
        guard let current = selected else { return }
        var args = ["split","-s",current.session,"-b",current.block,"--split",direction,"--json"]
        if let p = currentProject { args += ["-c",p.path] }
        args += Launch.terminal.arguments(local:current.host.isEmpty)
        updatePane(args)
    }
    func focusPane(_ id:String) {
        guard let current = selected, current.block != id else { return }
        selected = current.withBlock(id)
        if zoomedBlock != nil { zoomedBlock = id }
        Task {
            do {
                _ = try await Task.detached {
                    try Rex(current.host).run(["focus","-s",current.session,id])
                }.value
            } catch { notice = error.localizedDescription }
        }
    }
    func moveFocus(_ direction:String) {
        guard let selected, let tiles = currentSession?.tabs?.first(where:{$0.id == selected.tab})?.tiles,
              let active = tiles.first(where:{$0.id == selected.block}), active.rect.count == 4 else { return }
        let r = active.rect
        var nearest: (String,Double)?
        for tile in tiles where tile.id != active.id && tile.rect.count == 4 {
            let t = tile.rect
            let dx = t[0]+t[2]/2-r[0]-r[2]/2, dy = t[1]+t[3]/2-r[1]-r[3]/2
            let gap = (direction == "left" || direction == "right") ? abs(dx) - (r[2]+t[2])/2 : abs(dy) - (r[3]+t[3])/2
            guard gap > -0.0001, ["left":-dx,"right":dx,"up":-dy,"down":dy][direction] ?? 0 > 0 else { continue }
            let score = gap * 10 + dx*dx + dy*dy
            if score < (nearest?.1 ?? .infinity) { nearest = (tile.id,score) }
        }
        if let nearest { focusPane(nearest.0) }
    }
    func closePane() {
        guard let s = selected, let session = currentSession,
              let tab = session.tabs?.first(where:{$0.id == s.tab}) else { return }
        closeTab(s,session,tab,block:s.block)
    }
}

extension Model.Selection {
    func withBlock(_ id:String) -> Self {
        .init(host:host,session:session,tab:tab,block:id,socket:socket)
    }
}

struct PaneGrid: View {
    @ObservedObject var m: Model
    let current: Model.Selection
    let visible: Bool
    @State private var lastLayout: [Tile] = []
    private var tab:Tab? {
        m.snapshots[current.host]?.sessions?.first { $0.id == current.session }?.tabs?
            .first { $0.id == current.tab }
    }
    var layout:[Tile] {
        let tiles = tab?.tiles ?? lastLayout
        guard tiles.contains(where:{$0.id == current.block}), tiles.allSatisfy({$0.rect.count == 4}) else {
            return [Tile(id:current.block,rect:[0,0,1,1])]
        }
        return tiles
    }
    var body: some View {
        GeometryReader { area in
            ZStack(alignment:.topLeading) {
                ForEach(layout) { tile in
                    let selected = tile.id == current.block
                    let zoom = m.zoomedBlock == current.block
                    let r = zoom && selected ? [0.0,0,1,1] : tile.rect
                    ShellPane(selection:current.withBlock(tile.id),
                              agentRunning:tab?.foregroundAgent(in:tile.id) != nil,
                              codexID:current.host.isEmpty ? tab?.codexSessions?[tile.id] : nil,
                              projectPath:m.currentProject?.path,active:visible && selected,visible:visible && (!zoom || selected),
                              closing:m.closing?.includes(host:current.host,tab:current.tab,block:tile.id) == true,
                              disconnected:{ m.agentChanged(current.host) }) {
                        m.focusPane(tile.id)
                    }
                        .frame(width:max(1,area.size.width*r[2]),height:max(1,area.size.height*r[3]))
                        .overlay {
                            if layout.count > 1 && !zoom {
                                Rectangle().strokeBorder(selected ? Ink.mint.opacity(0.65) : Ink.seam,lineWidth:1)
                                    .allowsHitTesting(false)
                            }
                        }.offset(x:area.size.width*r[0],y:area.size.height*r[1])
                        .opacity(zoom && !selected ? 0 : 1).allowsHitTesting(!zoom || selected)
                }
            }
        }.onChange(of:layout,initial:true) { _,v in lastLayout = v }
    }
}

private struct ShellPane: View {
    let selection: Model.Selection
    let agentRunning:Bool
    let codexID:UUID?
    let projectPath:String?
    let active: Bool
    let visible: Bool
    let closing: Bool
    var disconnected: () -> Void = {}
    let activate: ()->Void
    @AppStorage("terminalSize") var size = 13
    @State private var failure: String?
    @State private var retry = 0
    @State private var lastRetry:ContinuousClock.Instant?
    @State private var links:[String:URL] = [:]
    @State private var indexedID:UUID?
    var body: some View {
        ZStack {
            GhosttyPane(selection:selection,agentRunning:agentRunning,labels:indexedID == codexID ? links : [:],projectPath:projectPath,failure:$failure,active:active && failure == nil,visible:visible,size:size,activate:activate)
                .id(retry)
                .task(id:visible ? codexID : nil) {
                    guard visible, let id = codexID else { links = [:]; indexedID = nil; return }
                    let directory = projectPath
                    let worker = Task.detached(priority:.utility) {
                        var index = CodexHTMLLinks()
                        var file:URL?
                        while !Task.isCancelled {
                            if file == nil { file = CodexHTMLLinks.rollout(id) }
                            if let file, let found = index.refresh(file,directory:directory) {
                                await MainActor.run {
                                    guard !Task.isCancelled else { return }
                                    if links != found { links = found }
                                    indexedID = id
                                }
                            }
                            try? await Task.sleep(for:.seconds(1))
                        }
                    }
                    await withTaskCancellationHandler(operation:{ await worker.value },onCancel:{ worker.cancel() })
                }
                .allowsHitTesting(failure == nil)
                .onChange(of:failure) { _,message in
                    if message != nil && !closing { disconnected() }
                }
            if let failure, !closing {
                ReconnectOverlay(message:failure) {
                    if !active { activate() }
                    reconnect()
                }
                .task(id:active) {
                    // Retry the same stream once. Never create a tab, replay
                    // user input or take ownership from a background device.
                    guard active, visible, NSApp.isActive,
                          lastRetry.map({ $0.duration(to:.now) > .seconds(15) }) ?? true else { return }
                    try? await Task.sleep(for:.milliseconds(650))
                    guard !Task.isCancelled, NSApp.isActive, self.failure != nil else { return }
                    reconnect()
                }
            }
        }
    }

    private func reconnect() {
        lastRetry = .now
        failure = nil
        retry += 1
    }
}

struct ReconnectOverlay: View {
    let message: String
    let reconnect: () -> Void

    var body: some View {
        Color.black.opacity(0.64).overlay {
            ViewThatFits {
                VStack(spacing:8) {
                    Image(systemName:"exclamationmark.triangle.fill")
                        .font(.system(size:25)).foregroundStyle(.orange).accessibilityHidden(true)
                    Text(message).font(.system(size:16,weight:.semibold)).lineLimit(3)
                    Text(L("当前无法输入，请重新连接终端。"))
                        .font(.callout).foregroundStyle(.secondary)
                    retryButton.padding(.top,8)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth:264).padding(20)
                .background(Ink.chrome,in:RoundedRectangle(cornerRadius:15))
                .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(.white.opacity(0.16)))
                .shadow(color:.black.opacity(0.35),radius:16,y:6)
                // Keep the action reachable even in a shallow split.
                retryButton
            }.padding(8)
        }
    }

    private var retryButton: some View {
        Button(action:reconnect) {
            Label(L("重新连接"),systemImage:"arrow.clockwise")
                .font(.system(size:14,weight:.semibold))
                .foregroundStyle(Ink.pane)
                .frame(maxWidth:212,minHeight:36)
                .background(Ink.mint,in:RoundedRectangle(cornerRadius:8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(message)
    }
}
