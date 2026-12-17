import SwiftUI
import Quartz
import WebKit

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
            case .file, .markdown, .html:
                let markdown: MarkdownDocument?
                if case .markdown(let document) = item { markdown = document } else { markdown = nil }
                let html: String?
                if case .html(let document) = item { html = document } else { html = nil }
                let size = window.contentLayoutRect.size
                let panel = NSPanel(contentRect:NSRect(x:0,y:0,width:min(1050,size.width-50),height:min(820,size.height-80)),
                                    styleMask:[.titled,.fullSizeContentView],backing:.buffered,defer:false)
                panel.appearance = NSAppearance(named:.darkAqua)
                panel.titleVisibility = .hidden
                panel.titlebarAppearsTransparent = true
                let content = FilePreview(url:url,markdown:markdown,html:html) { [weak panel] in
                    if let panel { panel.sheetParent?.endSheet(panel) }
                }
                panel.contentView = NSHostingView(rootView:content.frame(width:panel.frame.width,height:panel.frame.height).ignoresSafeArea())
                await window.beginSheet(panel)
            }
        }
    }

    enum Item { case missing, folder, reveal, image(CGImage), file, markdown(MarkdownDocument), html(String) }

    // Never pass terminal text to a shell or launch the selected file as a program.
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
        if ["html","htm"].contains(url.pathExtension.lowercased()),
           let size = info.fileSize, size <= 8*1024*1024,
           let html = try? String(contentsOf:url,encoding:.utf8) { return .html(html) }
        return .file
    }
}

private struct FilePreview: View {
    let url: URL
    let markdown: MarkdownDocument?
    let html: String?
    let close: () -> Void
    @State private var source = false
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:4) {
                Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Spacer()
                if markdown != nil || html != nil {
                    Button { source.toggle() } label: {
                        Label(source ? L("预览") : L("源码"),systemImage:source ? "eye" : "chevron.left.forwardslash.chevron.right")
                            .foregroundStyle(Ink.mint)
                    }
                    Divider().frame(height:15)
                }
                if html != nil {
                    Button(L("在浏览器中打开")) {
                        if let browser = NSWorkspace.shared.urlForApplication(toOpen:URL(string:"https://example.com")!) {
                            NSWorkspace.shared.open([url],withApplicationAt:browser,configuration:NSWorkspace.OpenConfiguration())
                        }
                    }
                }
                Button(L("在 Finder 中显示")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Button(action:close) { Image(systemName:"xmark.circle.fill").font(.system(size:17)) }
                    .keyboardShortcut(.cancelAction).help(L("关闭预览"))
            }.buttonStyle(PreviewActionStyle()).padding(.horizontal,10).frame(height:44).background(Ink.chrome)
            if let markdown {
                MarkdownPreview(document:markdown,source:source)
            } else if let html {
                if source {
                    TextEditor(text:.constant(html)).font(.system(size:13,design:.monospaced))
                } else {
                    HTMLPreview(html:html)
                }
            } else {
                QuickLookFile(url:url)
            }
        }
    }
}

// Render self-contained reports without giving their scripts a file origin,
// browser cookies, access to sibling files or a network connection.
private struct HTMLPreview: NSViewRepresentable {
    let html:String
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context:Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame:.zero,configuration:config)
        view.navigationDelegate = context.coordinator
        let policy = "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data: blob:; font-src data:; media-src data: blob:; base-uri 'none'; form-action 'none'"
        let header = #"<meta http-equiv="Content-Security-Policy" content="\#(policy)">"#
        view.loadHTMLString("<!doctype html>" + header + html,baseURL:nil)
        return view
    }
    func updateNSView(_ view:WKWebView,context:Context) {}
    final class Coordinator:NSObject, WKNavigationDelegate {
        func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,
                     decisionHandler:@escaping (WKNavigationActionPolicy) -> Void) {
            let local = action.request.url?.scheme == "about" && action.targetFrame?.isMainFrame == true
            decisionHandler(local ? .allow : .cancel)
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
