// Uygulama simgesini üretir: swift Icon.swift  -> AppIcon.icns
import Cocoa

func render(_ size: CGFloat) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = size / 1024
    // macOS simge ızgarası: 1024 içinde 824'lük yuvarlatılmış kare.
    let tile = NSRect(x: 100, y: 100, width: 824, height: 824).applying(.init(scaleX: scale, y: scale))
    let path = NSBezierPath(roundedRect: tile, xRadius: 185 * scale, yRadius: 185 * scale)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowOffset = NSSize(width: 0, height: -10 * scale)
    shadow.shadowBlurRadius = 20 * scale
    shadow.set()
    NSColor.black.setFill()
    path.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(colors: [NSColor(calibratedRed: 0.10, green: 0.11, blue: 0.16, alpha: 1),
                        NSColor(calibratedRed: 0.17, green: 0.13, blue: 0.27, alpha: 1)])!
        .draw(in: path, angle: -70)

    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    // Arka plan ızgarası
    NSColor.white.withAlphaComponent(0.06).setStroke()
    for i in 1 ..< 6 {
        let y = tile.minY + tile.height * CGFloat(i) / 6
        let line = NSBezierPath()
        line.move(to: NSPoint(x: tile.minX, y: y))
        line.line(to: NSPoint(x: tile.maxX, y: y))
        line.lineWidth = 4 * scale
        line.stroke()
    }
    // Nabız çizgisi
    let points: [(CGFloat, CGFloat)] = [(0.0, 0.5), (0.28, 0.5), (0.36, 0.62), (0.44, 0.5), (0.5, 0.5), (0.56, 0.2),
                                        (0.64, 0.84), (0.71, 0.38), (0.76, 0.5), (1.0, 0.5)]
    let pulse = NSBezierPath()
    for (index, point) in points.enumerated() {
        let p = NSPoint(x: tile.minX + tile.width * point.0, y: tile.minY + tile.height * point.1)
        index == 0 ? pulse.move(to: p) : pulse.line(to: p)
    }
    pulse.lineWidth = 58 * scale
    pulse.lineJoinStyle = .round
    pulse.lineCapStyle = .round
    let glow = NSShadow()
    glow.shadowColor = NSColor(calibratedRed: 1, green: 0.3, blue: 0.5, alpha: 0.9)
    glow.shadowBlurRadius = 60 * scale
    glow.set()
    NSGradient(colors: [NSColor(calibratedRed: 0.30, green: 0.62, blue: 1.0, alpha: 1),
                        NSColor(calibratedRed: 1.0, green: 0.36, blue: 0.56, alpha: 1),
                        NSColor(calibratedRed: 1.0, green: 0.74, blue: 0.22, alpha: 1)])!
        .draw(in: pulse.strokedPath(), angle: 0)
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    path.addClip()
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.14), NSColor.white.withAlphaComponent(0)])!
        .draw(in: NSRect(x: tile.minX, y: tile.midY, width: tile.width, height: tile.height / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

extension NSBezierPath {
    func strokedPath() -> NSBezierPath {
        let cgPath = self.cgPath.copy(strokingWithWidth: lineWidth, lineCap: .round, lineJoin: .round, miterLimit: 10)
        return NSBezierPath(cgPath: cgPath)
    }
}

let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Nabiz.iconset")
try? FileManager.default.removeItem(at: dir)
try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(CGFloat(base)).write(to: dir.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(CGFloat(base * 2)).write(to: dir.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", dir.path, "-o", "AppIcon.icns"]
try! task.run()
task.waitUntilExit()
print(task.terminationStatus == 0 ? "AppIcon.icns hazır" : "iconutil hatası")
