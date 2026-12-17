import SwiftUI

@MainActor final class AppUpdates: ObservableObject {
    enum Phase { case idle, checking, current, downloading, verifying, restarting }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var release: AppRelease?
    @Published private(set) var error: String?
    private let defaults: UserDefaults
    private let automaticKey = AppRelease.development ? "devAutoCheckUpdates" : "autoCheckUpdates"
    init(defaults:UserDefaults = .standard) {
        self.defaults = defaults
        automatic = defaults.object(forKey:automaticKey) as? Bool ?? !AppRelease.development
    }

    @Published var automatic: Bool {
        didSet {
            defaults.set(automatic,forKey:automaticKey)
            schedule()
        }
    }
    private var timer: Timer?
    var busy: Bool { phase != .idle && phase != .current }
    var installing: Bool { busy && phase != .checking }
    var status: String {
        switch phase {
        case .idle: return L("检查更新")
        case .checking: return L("正在检查…")
        case .current: return L("已是最新版本")
        case .downloading: return L("正在下载…")
        case .verifying: return L("正在校验…")
        case .restarting: return L("正在重启…")
        }
    }

    func schedule() {
        timer?.invalidate()
        guard automatic else { return }
        check()
        timer = Timer.scheduledTimer(withTimeInterval:24 * 3600,repeats:true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
    }

    func check() {
        guard !busy else { return }
        phase = .checking
        error = nil
        Task {
            do {
                release = try await Task.detached(priority:.utility) { try AppRelease.latest() }.value
                phase = release == nil ? .current : .idle
            } catch {
                self.error = error.localizedDescription
                phase = .idle
            }
        }
    }

    func install(canRestart:@escaping () -> Bool) {
        guard !AppRelease.development, let release, !busy else { return }
        error = nil
        phase = .downloading
        let target = Bundle.main.bundleURL
        Task {
            do {
                let prepared = try await Task.detached(priority:.userInitiated) { [weak self] in
                    try release.prepare(for:target) {
                        Task { @MainActor [weak self] in
                            if self?.phase == .downloading { self?.phase = .verifying }
                        }
                    }
                }.value
                guard canRestart() else {
                    prepared.discard()
                    self.error = L("更新已暂停。请先处理未完成的操作，再重试。")
                    phase = .idle
                    return
                }
                phase = .restarting
                try await prepared.install { url in
                    let config = NSWorkspace.OpenConfiguration()
                    config.createsNewApplicationInstance = true
                    let next = try await NSWorkspace.shared.openApplication(at:url,configuration:config)
                    guard next.processIdentifier != ProcessInfo.processInfo.processIdentifier, !next.isTerminated else {
                        throw UpdateError.launch
                    }
                }
                phase = .idle
                NSApp.terminate(nil)
            } catch {
                self.error = error.localizedDescription
                phase = .idle
            }
        }
    }
}

struct UpdateButton: View {
    @ObservedObject var updates: AppUpdates
    let canRestart: () -> Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var presented = false
    @State private var hover = false
    @State private var shine = false

    var body: some View {
        Button {
            presented.toggle()
            if presented && updates.automatic && updates.phase == .idle && updates.release == nil && updates.error == nil { updates.check() }
        } label: {
            if AppRelease.development {
                HStack(spacing:5) {
                    Image(systemName:"chevron.left.forwardslash.chevron.right")
                    Text("DEV").fontWeight(.bold)
                    if updates.release != nil { Circle().frame(width:5,height:5) }
                }.font(.system(size:11,design:.monospaced)).foregroundStyle(Ink.mint)
                    .padding(.horizontal,8).frame(height:21)
                    .background(Ink.mint.opacity(hover ? 0.22 : 0.11),in:Capsule())
            } else if updates.installing {
                HStack(spacing:5) {
                    ProgressView().controlSize(.mini)
                    Text(updates.status)
                }.foregroundStyle(Ink.mint)
            } else if let release = updates.release {
                HStack(spacing:5) {
                    Image(systemName:"arrow.up.circle.fill").font(.system(size:14))
                    Text(L("新版本 %@",release.version)).font(.system(size:12,weight:.semibold,design:.rounded))
                }
                .foregroundStyle(Ink.pane).padding(.horizontal,9).frame(height:23)
                .background(LinearGradient(colors:[Ink.mint,Color(red:0.75,green:1,blue:0.64)],
                                           startPoint:.leading,endPoint:.trailing),in:Capsule())
                .overlay {
                    if !reduceMotion {
                        GeometryReader { geo in
                            Rectangle().fill(LinearGradient(colors:[.clear,.white.opacity(0.55),.clear],
                                                            startPoint:.leading,endPoint:.trailing))
                                .frame(width:26,height:44).rotationEffect(.degrees(22))
                                .offset(x:shine ? geo.size.width+10 : -38,y:-10)
                        }.clipShape(Capsule()).allowsHitTesting(false)
                        .task {
                            while !Task.isCancelled {
                                shine = false
                                try? await Task.sleep(for:.milliseconds(700))
                                guard !Task.isCancelled else { return }
                                withAnimation(.easeInOut(duration:0.9)) { shine = true }
                                try? await Task.sleep(for:.seconds(8))
                            }
                        }
                    }
                }
                .shadow(color:Ink.mint.opacity(hover ? 0.55 : 0.24),radius:hover ? 6 : 3)
                .brightness(hover ? 0.09 : 0)
            } else {
                HStack(spacing:4) {
                    Image(systemName:"arrow.triangle.2.circlepath")
                    Text("v" + AppRelease.current).monospacedDigit()
                }.font(.system(size:11,weight:.medium)).foregroundStyle(hover ? Ink.mint : Color.secondary)
                    .frame(height:25).contentShape(Rectangle())
            }
        }.buttonStyle(.plain).onHover { hover = $0 }
            .help(L("软件更新")).fixedSize()
            .popover(isPresented:$presented,arrowEdge:.top) {
                UpdatePopover(updates:updates,canRestart:canRestart)
                    .font(.body).environment(\.colorScheme,.dark)
            }
    }
}

private struct UpdatePopover: View {
    @ObservedObject var updates: AppUpdates
    let canRestart: () -> Bool

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:11) {
                Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:44,height:44)
                VStack(alignment:.leading,spacing:3) {
                    Text("Rex Projects").font(.system(size:16,weight:.semibold,design:.rounded))
                    Text(L("当前版本 %@",AppRelease.current)).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                if updates.busy { ProgressView().controlSize(.small) }
            }
            if AppRelease.development {
                let date = Bundle.main.object(forInfoDictionaryKey:"RexBuildDate") as? String ?? ""
                Label(L("开发版 · %@",date),systemImage:"hammer.fill")
                    .fontWeight(.semibold).foregroundStyle(Ink.mint)
                Text(L("请用本地源码更新。检查正式版只会显示发布信息，不会替换开发版。"))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                if let release = updates.release {
                    Link(L("查看正式版 %@ ↗",release.version),destination:URL(string:AppRelease.site + "/tag/v" + release.version)!)
                } else if updates.phase == .current {
                    Text(L("暂无更高版本的正式版")).foregroundStyle(.secondary)
                }
            } else if let release = updates.release {
                HStack {
                    Label(L("新版本 %@",release.version),systemImage:"sparkles")
                        .fontWeight(.semibold).foregroundStyle(Ink.mint)
                    Spacer()
                    Link(L("更新说明 ↗"),destination:URL(string:AppRelease.site + "/tag/v" + release.version)!)
                }
                Text(L("只重启 Rex Projects，服务器上的终端会话会保留。"))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Button { updates.install(canRestart:canRestart) } label: {
                    Label(updates.busy ? updates.status : L("更新并重启"),systemImage:"arrow.down.circle.fill")
                        .fontWeight(.semibold).foregroundStyle(Ink.pane).frame(maxWidth:.infinity,minHeight:34)
                        .background(Ink.mint,in:RoundedRectangle(cornerRadius:8)).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(updates.busy)
            } else if updates.phase == .current {
                Label(updates.status,systemImage:"checkmark.circle.fill").foregroundStyle(Ink.mint)
            }
            if let error = updates.error {
                Text(error).foregroundStyle(.orange).font(.callout).textSelection(.enabled)
                    .fixedSize(horizontal:false,vertical:true)
                Link(L("前往 GitHub 下载 ↗"),destination:URL(string:AppRelease.site + "/latest")!)
            }
            Divider()
            HStack {
                Toggle(L("自动检查更新"),isOn:$updates.automatic).toggleStyle(.checkbox)
                Spacer()
                Button(updates.phase == .checking ? updates.status : L("检查更新")) { updates.check() }
                    .disabled(updates.busy)
            }.controlSize(.small)
        }.padding(18).frame(width:324).lineLimit(nil).tint(Ink.mint)
    }
}
