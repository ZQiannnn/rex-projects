import SwiftUI

// Original 24-unit vector marks. AppKit and SwiftUI share the same scalable images.
enum AgentMark: String, CaseIterable {
    case claude, codex, pi

    private static let images = Dictionary(uniqueKeysWithValues: allCases.map { mark in
        let icon = NSImage(size: NSSize(width: 16, height: 16), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            defer { ctx.restoreGState() }
            ctx.translateBy(x: rect.minX, y: rect.minY)
            ctx.scaleBy(x: rect.width / 24, y: rect.height / 24)
            mark.draw(ctx)
            return true
        }
        return (mark, icon)
    })

    var image: NSImage { Self.images[self]! }

    private func draw(_ ctx: CGContext) {
        switch self {
        case .claude:
            ctx.translateBy(x: 12, y: 12)
            ctx.setFillColor(NSColor(srgbRed: 1, green: 0.54, blue: 0.34, alpha: 1).cgColor)
            ctx.fillEllipse(in: CGRect(x: -4, y: -4, width: 8, height: 8))
            for i in 0..<12 {
                let length: CGFloat = [11.8, 10.6, 11.2][i % 3]
                ctx.move(to: CGPoint(x: -1.7, y: -2))
                ctx.addLine(to: CGPoint(x: -1, y: -length + 0.3))
                ctx.addLine(to: CGPoint(x: 1.25, y: -length))
                ctx.addLine(to: CGPoint(x: 1.6, y: -2))
                ctx.fillPath()
                ctx.rotate(by: .pi / 6)
            }
        case .codex:
            ctx.setFillColor(NSColor(srgbRed: 0.37, green: 0.75, blue: 1, alpha: 1).cgColor)
            ctx.addPath(CGPath(roundedRect: CGRect(x: 0.5, y: 2, width: 23, height: 20),
                               cornerWidth: 7, cornerHeight: 7, transform: nil))
            ctx.fillPath()
            ctx.setBlendMode(.clear)
            ctx.setLineWidth(2.65)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addLines(between: [CGPoint(x: 6.2,y: 8), CGPoint(x: 10.5,y: 12), CGPoint(x: 6.2,y: 16)])
            ctx.move(to: CGPoint(x: 13, y: 16))
            ctx.addLine(to: CGPoint(x: 17.7, y: 16))
            ctx.strokePath()
        case .pi:
            ctx.setFillColor(NSColor(srgbRed: 0.76, green: 0.65, blue: 1, alpha: 1).cgColor)
            // Stepped pi with square terminals, legible at toolbar size.
            for tile in [CGRect(x: 1, y: 6, width: 3, height: 5),
                         CGRect(x: 4, y: 3, width: 19, height: 4),
                         CGRect(x: 6, y: 7, width: 4, height: 11),
                         CGRect(x: 3, y: 18, width: 7, height: 3),
                         CGRect(x: 15, y: 7, width: 4, height: 11),
                         CGRect(x: 15, y: 18, width: 7, height: 3)] { ctx.fill(tile) }
        }
    }
}

extension Tab {
    func agentMark(in block: String? = nil) -> AgentMark? {
        foregroundAgent(in: block).flatMap { AgentMark(rawValue: $0.lowercased()) }
    }
}

struct AgentIcon: View {
    let mark: AgentMark
    var size: CGFloat = 15
    var body: some View {
        Image(nsImage: mark.image).resizable().frame(width: size, height: size).accessibilityHidden(true)
    }
}
