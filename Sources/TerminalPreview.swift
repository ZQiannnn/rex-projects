import SwiftUI
import Quartz

@MainActor
enum TerminalPreview {
    static func open(_ url:URL, in window:NSWindow) {
        guard window.attachedSheet == nil else { return }
        if !url.isFileURL {
            if let scheme = url.scheme?.lowercased(), ["http","https"].contains(scheme) {
                NSWorkspace.shared.open(url)
            }
            return
        }
        Task { [weak window] in
            let item = await Task.detached(priority:.userInitiated) { inspect(url) }.value
            guard let window, window.isVisible, window.attachedSheet == nil else { return }
            switch item {
            case .missing:
                let alert = NSAlert()
                alert.messageText = L("无法打开文件")
                alert.informativeText = url.path
                await alert.beginSheetModal(for:window)
            case .folder:
                NSWorkspace.shared.selectFile(nil,inFileViewerRootedAtPath:url.path)
            case .reveal:
                NSWorkspace.shared.activateFileViewerSelecting([url])
            case .image(let image):
                ImagePreview.present(image,originalPath:nil,in:window,isOriginal:true)
            case .file, .markdown:
                let markdown: MarkdownDocument?
                if case .markdown(let document) = item { markdown = document } else { markdown = nil }
                let size = window.contentLayoutRect.size
                let panel = NSPanel(contentRect:NSRect(x:0,y:0,width:min(1050,size.width-50),height:min(820,size.height-80)),
                                    styleMask:[.titled,.fullSizeContentView],backing:.buffered,defer:false)
                panel.appearance = NSAppearance(named:.darkAqua)
                panel.titleVisibility = .hidden
                panel.titlebarAppearsTransparent = true
                let content = FilePreview(url:url,markdown:markdown) { [weak panel] in
                    if let panel { panel.sheetParent?.endSheet(panel) }
                }
                panel.contentView = NSHostingView(rootView:content.frame(width:panel.frame.width,height:panel.frame.height).ignoresSafeArea())
                await window.beginSheet(panel)
            }
        }
    }

    enum Item { case missing, folder, reveal, image(CGImage), file, markdown(MarkdownDocument) }

    // Never launch a program, execute a script, or interpret terminal text as a command.
    nonisolated static func inspect(_ url:URL) -> Item {
        guard let info = try? url.resourceValues(forKeys:[.isDirectoryKey,.isRegularFileKey,.isPackageKey,.isSymbolicLinkKey,.fileSizeKey]) else { return .missing }
        if info.isPackage == true || info.isSymbolicLink == true { return .reveal }
        if info.isDirectory == true { return .folder }
        guard info.isRegularFile == true else { return .reveal }
        if ["png","jpg","jpeg","webp","heic"].contains(url.pathExtension.lowercased()),
           let image = ImagePreview.readOriginal(url.path,allowPhotos:true) { return .image(image) }
        if ["md","markdown","mdown"].contains(url.pathExtension.lowercased()),
           let size = info.fileSize, size <= 2*1024*1024, let document = try? MarkdownDocument(url:url) {
            return .markdown(document)
        }
        return .file
    }
}

private struct FilePreview: View {
    let url: URL
    let markdown: MarkdownDocument?
    let close: () -> Void
    @State private var source = false
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:4) {
                Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Spacer()
                if markdown != nil {
                    Button { source.toggle() } label: {
                        Label(source ? L("预览") : L("源码"),systemImage:source ? "eye" : "chevron.left.forwardslash.chevron.right")
                            .foregroundStyle(Ink.mint)
                    }
                    Divider().frame(height:15)
                }
                Button(L("在 Finder 中显示")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Button(action:close) { Image(systemName:"xmark.circle.fill").font(.system(size:17)) }
                    .keyboardShortcut(.cancelAction).help(L("关闭预览"))
            }.buttonStyle(PreviewActionStyle()).padding(.horizontal,10).frame(height:44).background(Ink.chrome)
            if let markdown {
                MarkdownPreview(document:markdown,source:source)
            } else {
                QuickLookFile(url:url)
            }
        }
    }
}

private struct QuickLookFile: NSViewRepresentable {
    let url: URL
    func makeNSView(context:Context) -> QLPreviewView {
        let view = QLPreviewView(frame:.zero,style:.normal)!
        view.autostarts = false
        view.previewItem = url as NSURL
        return view
    }
    func updateNSView(_ view:QLPreviewView,context:Context) {}
    static func dismantleNSView(_ view:QLPreviewView,coordinator:()) { view.close() }
}

struct PreviewActionStyle: ButtonStyle {
    func makeBody(configuration:Configuration) -> some View {
        Feedback(configuration:configuration)
    }

    private struct Feedback: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .padding(.horizontal,7).frame(minWidth:30,minHeight:28)
                .background(.white.opacity(enabled && hovering ? 0.1 : 0),in:RoundedRectangle(cornerRadius:6))
                .contentShape(Rectangle())
                .opacity(enabled ? (configuration.isPressed ? 0.65 : 1) : 0.4)
                .pointerStyle(enabled ? .link : nil)
                .onHover { hovering = $0 }
        }
    }
}
