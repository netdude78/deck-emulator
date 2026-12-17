// Draws the app icon: swift tools/icon.swift <folder.iconset>
import AppKit
let dir = CommandLine.arguments[1]
for (pt, scale) in [16, 32, 128, 256, 512].flatMap({ p in [(p, 1), (p, 2)] }) {
    let px = pt * scale, n = CGFloat(px) / 1024
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ r: CGFloat, _ c: NSColor) { c.setFill(); NSBezierPath(roundedRect: NSRect(x: x * n, y: y * n, width: w * n, height: w * n), xRadius: r * n, yRadius: r * n).fill() }
    box(100, 100, 824, 185, NSColor(white: 0.12, alpha: 1))
    let lit: [Int: NSColor] = [1: .systemRed, 3: .systemGreen, 8: .systemBlue]
    for i in 0..<9 { box(190 + CGFloat(i % 3) * 226, 642 - CGFloat(i / 3) * 226, 192, 40, lit[i] ?? NSColor(white: 0.27, alpha: 1)) }
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"))
}
