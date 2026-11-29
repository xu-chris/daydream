// Draws Config/dmg-background.tiff, the backdrop of the disk image (see Scripts/dmg.sh).
// Run from the repository root:  swiftc -o /tmp/dmg-background Scripts/dmg-background.swift && /tmp/dmg-background
// It writes both resolutions and combines them into the one file Finder wants.
import AppKit

/// The disk image's backdrop: a sheet of squared notebook paper with one pencilled arrow
/// from where the app sits to where Applications sits.
func draw(scale: CGFloat) -> Data {
    let w = 660, h = 400
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(CGFloat(w) * scale), pixelsHigh: Int(CGFloat(h) * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: w, height: h)
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    // The bitmap is 660×400 points whatever its pixel size, so the context already draws in points.
    // y grows upward here; Finder measures icon places from the top.
    func y(_ fromTop: CGFloat) -> CGFloat { CGFloat(h) - fromTop }

    ctx.setFillColor(CGColor(red: 0.975, green: 0.968, blue: 0.945, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

    // Squared paper.
    ctx.setStrokeColor(CGColor(red: 0.42, green: 0.48, blue: 0.62, alpha: 0.16))
    ctx.setLineWidth(0.5)
    var x: CGFloat = 10
    while x < CGFloat(w) { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: CGFloat(h))); x += 20 }
    var line: CGFloat = 10
    while line < CGFloat(h) { ctx.move(to: CGPoint(x: 0, y: line)); ctx.addLine(to: CGPoint(x: CGFloat(w), y: line)); line += 20 }
    ctx.strokePath()

    // A soft light from the top left, a little shade at the edges: paper, not a flat fill.
    let space = CGColorSpaceCreateDeviceRGB()
    let glow = CGGradient(colorsSpace: space, colors: [CGColor(red: 1, green: 1, blue: 1, alpha: 0.55), CGColor(red: 1, green: 1, blue: 1, alpha: 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 150, y: y(60)), startRadius: 0, endCenter: CGPoint(x: 150, y: y(60)), endRadius: 420, options: [])
    let shade = CGGradient(colorsSpace: space, colors: [CGColor(red: 0.3, green: 0.26, blue: 0.2, alpha: 0), CGColor(red: 0.3, green: 0.26, blue: 0.2, alpha: 0.10)] as CFArray, locations: [0.55, 1])!
    ctx.drawRadialGradient(shade, startCenter: CGPoint(x: 330, y: 200), startRadius: 0, endCenter: CGPoint(x: 330, y: 200), endRadius: 430, options: [])

    // The arrow, in the blue of the app icon's ink, drawn by hand: a shaft that dips a little,
    // and a head whose two strokes are not quite alike.
    let ink = CGColor(red: 0.17, green: 0.25, blue: 0.66, alpha: 0.92)
    ctx.setStrokeColor(ink)
    ctx.setLineCap(.round); ctx.setLineJoin(.round)
    let mid = y(172)
    ctx.setLineWidth(4.2)
    ctx.move(to: CGPoint(x: 282, y: mid + 3))
    ctx.addCurve(to: CGPoint(x: 376, y: mid), control1: CGPoint(x: 310, y: mid - 7), control2: CGPoint(x: 348, y: mid - 6))
    ctx.strokePath()
    ctx.setLineWidth(4.0)
    ctx.move(to: CGPoint(x: 358, y: mid + 15))
    ctx.addQuadCurve(to: CGPoint(x: 377, y: mid), control: CGPoint(x: 371, y: mid + 6))
    ctx.addQuadCurve(to: CGPoint(x: 356, y: mid - 13), control: CGPoint(x: 369, y: mid - 5))
    ctx.strokePath()

    return rep.representation(using: .tiff, properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.lzw])!
}
let folder = FileManager.default.temporaryDirectory
let small = folder.appendingPathComponent("dmg-background.tiff"), large = folder.appendingPathComponent("dmg-background@2x.tiff")
try draw(scale: 1).write(to: small)
try draw(scale: 2).write(to: large)
let combine = Process()
combine.executableURL = URL(fileURLWithPath: "/usr/bin/tiffutil")
combine.arguments = ["-cathidpicheck", small.path, large.path, "-out", "Config/dmg-background.tiff"]
try combine.run()
combine.waitUntilExit()
