import AppKit

enum Brand {
    // Point-aligned template for the menu bar. AppKit handles luminance and selection.
    static let menuIcon: NSImage = {
        let image = NSImage(size: NSSize(width:19,height:18), flipped:true) { _ in
            let mark = NSBezierPath()
            mark.move(to:.init(x:1,y:2))
            mark.line(to:.init(x:8.5,y:2))
            mark.curve(to:.init(x:10.4,y:10.7), controlPoint1:.init(x:14,y:2), controlPoint2:.init(x:15,y:9))
            mark.line(to:.init(x:13.5,y:16))
            mark.line(to:.init(x:9.8,y:16))
            mark.line(to:.init(x:7,y:11))
            mark.line(to:.init(x:4.4,y:11))
            mark.line(to:.init(x:4.4,y:16))
            mark.line(to:.init(x:1,y:16))
            mark.line(to:.init(x:1,y:10.7))
            mark.line(to:.init(x:4,y:6.5))
            mark.close()
            mark.move(to:.init(x:5.3,y:4.8))
            mark.line(to:.init(x:8.5,y:4.8))
            mark.curve(to:.init(x:8.5,y:8.2),controlPoint1:.init(x:10.9,y:4.8),controlPoint2:.init(x:10.9,y:8.2))
            mark.line(to:.init(x:5.3,y:8.2))
            mark.close()
            mark.windingRule = .evenOdd
            NSColor.black.setFill()
            mark.fill()
            NSBezierPath(roundedRect:.init(x:14,y:14,width:4.5,height:2),xRadius:0.4,yRadius:0.4).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Rex AI"
        return image
    }()
}
