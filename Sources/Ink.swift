import SwiftUI

enum Ink {
    static let pane = Color(red:0.069,green:0.078,blue:0.096)
    static let rail = Color(red:0.137,green:0.141,blue:0.157)
    static let chrome = Color(red:0.102,green:0.11,blue:0.129)
    static let seam = Color.white.opacity(0.08)
    static let mint = Color(red:0.38,green:0.84,blue:0.78)

    static func accent(_ project:Project, in projects:[Project]) -> Color {
        let rgb = project.displayRGB(in:projects)
        let base = Color(red:Double(rgb >> 16 & 255)/255, green:Double(rgb >> 8 & 255)/255, blue:Double(rgb & 255)/255)
        return base.mix(with:.white,by:0.18)
    }
}
