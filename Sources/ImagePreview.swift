import SwiftUI
import ImageIO

@MainActor
struct ImagePreview: View {
    let thumbnail: CGImage
    let originalPath: String?
    let isOriginal: Bool
    @State private var original: CGImage?
    @State private var attemptedOriginal = false
    private var loading: Bool { originalPath != nil && !attemptedOriginal }
    private var image: CGImage { original ?? thumbnail }
    let close: () -> Void
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    nonisolated static func decode(_ png: Data, allowPhotos:Bool = false) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(png as CFData,nil),
              let type = CGImageSourceGetType(source) as String?,
              type == "public.png" || (allowPhotos && ["public.jpeg","org.webmproject.webp","public.heic"].contains(type)),
              let info = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int,
              let h = info[kCGImagePropertyPixelHeight] as? Int,
              (1...16384).contains(w), (1...16384).contains(h), w*h <= 24_000_000,
              CGImageSourceGetStatus(source) == .statusComplete,
              let image = CGImageSourceCreateImageAtIndex(source,0,nil) else { return nil }
        return image
    }

    nonisolated static func readOriginal(_ path: String, allowPhotos:Bool = false) -> CGImage? {
        let fd = open(path,O_RDONLY | O_NONBLOCK | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        var info = stat()
        let limit = 32 * 1024 * 1024
        guard fstat(fd,&info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= limit,
              let bytes = try? file.read(upToCount:limit), bytes.count == info.st_size else { return nil }
        return decode(bytes,allowPhotos:allowPhotos)
    }

    static func present(_ png: Data, originalPath: String?, in parent: NSWindow) -> Bool {
        guard parent.attachedSheet == nil, let image = decode(png) else { return false }
        present(image,originalPath:originalPath,in:parent,isOriginal:false)
        return true
    }

    static func present(_ image: CGImage, originalPath:String?, in parent:NSWindow, isOriginal:Bool) {
        let w = image.width, h = image.height
        let area = parent.contentLayoutRect
        let width = min(1320,max(320,area.width-48))
        let height = min(max(220,area.height-60),max(280,width*CGFloat(h)/CGFloat(w)+44))
        let panel = NSPanel(contentRect:NSRect(x:0,y:0,width:width,height:height),
                            styleMask:[.titled,.fullSizeContentView],backing:.buffered,defer:false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.appearance = NSAppearance(named:.darkAqua)
        let preview = ImagePreview(thumbnail:image,originalPath:originalPath,isOriginal:isOriginal) { [weak panel] in
            if let panel { panel.sheetParent?.endSheet(panel) }
        }
        panel.contentView = NSHostingView(rootView:preview.frame(width:width,height:height).ignoresSafeArea())
        parent.beginSheet(panel)
    }

    private func bounded(_ scale:CGFloat) -> CGFloat { min(8,max(1,scale)) }

    var body: some View {
        let scale = bounded(zoom * pinch)
        VStack(spacing:0) {
            HStack(spacing:4) {
                Text(L("图片预览")).fontWeight(.medium).padding(.trailing,10)
                if !loading {
                    Text(!isOriginal && original == nil ? L("缩略图") : L("原图")).foregroundStyle(.secondary)
                    Text(String(image.width) + " × " + String(image.height)).foregroundStyle(.secondary).padding(.leading,10)
                }
                Spacer()
                Button { zoom = bounded(zoom / 1.5) } label: { Image(systemName:"minus") }
                    .keyboardShortcut("-",modifiers:.command).disabled(zoom <= 1).help(L("缩小图片"))
                Button { zoom = 1 } label: {
                    Text("\(Int((scale*100).rounded()))%").monospacedDigit().frame(width:46)
                }.keyboardShortcut("0",modifiers:.command).help(L("适应窗口"))
                Button { zoom = bounded(zoom * 1.5) } label: { Image(systemName:"plus") }
                    .keyboardShortcut("=",modifiers:.command).disabled(zoom >= 8).help(L("放大图片"))
                Divider().frame(height:16)
                Button(action:close) { Image(systemName:"xmark.circle.fill").font(.system(size:17)) }
                    .keyboardShortcut(.cancelAction).help(L("关闭预览"))
            }.buttonStyle(PreviewActionStyle()).padding(.horizontal,10).frame(height:44).background(Ink.chrome)
            if loading {
                ProgressView().controlSize(.small).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                canvas(scale:scale)
            }
        }.background(Ink.pane)
        .task {
            guard let path = originalPath, !attemptedOriginal else { return }
            let result = await Task.detached(priority:.userInitiated) { Self.readOriginal(path) }.value
            guard !Task.isCancelled else { return }
            original = result
            attemptedOriginal = true
        }
    }

    private func canvas(scale:CGFloat) -> some View {
        GeometryReader { area in
            let factor = min(area.size.width / CGFloat(image.width),area.size.height / CGFloat(image.height)) * scale
            ScrollView([.horizontal,.vertical]) {
                Image(decorative:image,scale:1).resizable()
                    .frame(width:CGFloat(image.width)*factor,height:CGFloat(image.height)*factor)
                    .onTapGesture(count:2) { zoom = zoom > 1 ? 1 : 2 }
                    .frame(minWidth:area.size.width,minHeight:area.size.height)
            }
            .simultaneousGesture(MagnifyGesture()
                .updating($pinch) { value,state,_ in state = value.magnification }
                .onEnded { zoom = bounded(zoom * $0.magnification) })
        }
    }
}
