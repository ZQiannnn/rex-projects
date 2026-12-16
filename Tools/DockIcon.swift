import AppKit

// Lay out the artwork like a resizable AppKit bezel. Use a slightly tighter
// corner cap while keeping the center and its highlights at their native scale.
let artwork = NSImage(contentsOfFile: "Assets/AppIcon.png")!
artwork.size = NSSize(width: 1254, height: 1254)
let canvas = 1200
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: canvas, pixelsHigh: canvas,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let context = NSGraphicsContext(bitmapImageRep: bitmap)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
context.imageInterpolation = .high
NSColor.clear.setFill()
NSRect(x: 0, y: 0, width: canvas, height: canvas).fill(using: .copy)
// Insets are measured from the visible tile. Keep the R and cursor together.
let src = [-14, 142, 208, 806, 872, 1028]
let dst = [-12, 121, 208, 806, 893, 1026]
func slice(_ stops: [Int], _ x: Int, _ y: Int, left: Int, bottom: Int) -> NSRect {
    NSRect(x: left + stops[x], y: bottom + stops[y],
           width: stops[x+1]-stops[x], height: stops[y+1]-stops[y])
}
for y in 0..<5 {
    for x in 0..<5 {
        artwork.draw(in: slice(dst, x, y, left: 93, bottom: 93),
                     from: slice(src, x, y, left: 117, bottom: 114),
                     operation: .copy, fraction: 1)
    }
}
NSGraphicsContext.restoreGraphicsState()
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/Dock.png"))
