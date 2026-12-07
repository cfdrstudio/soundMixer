// Draws the app icon and writes Resources/AppIcon.icns. Run from the project root:
//   swift scripts/make-icon.swift
import AppKit

func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

func capsule(_ r: NSRect) -> NSBezierPath {
    let radius = min(r.width, r.height) / 2
    return NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
}

/// Draws on a 1024-point canvas, following the macOS icon grid (824-point body).
func draw() {
    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = 24
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.set()
    color(0x221B4D).setFill()
    body.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(0x1B1640), ending: color(0x4B3A9E))!.draw(in: body, angle: 90)

    // Three faders: x position, knob height and accent colour.
    let faders: [(CGFloat, CGFloat, UInt32)] = [(310, 420, 0x34D5C8), (512, 640, 0x7EE081), (714, 510, 0xFFB454)]
    let bottom: CGFloat = 250, top: CGFloat = 774
    for (x, knob, accent) in faders {
        NSColor.white.withAlphaComponent(0.16).setFill()
        capsule(NSRect(x: x - 22, y: bottom, width: 44, height: top - bottom)).fill()
        color(accent).setFill()
        capsule(NSRect(x: x - 22, y: bottom, width: 44, height: knob - bottom)).fill()

        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        NSColor.white.setFill()
        capsule(NSRect(x: x - 72, y: knob - 44, width: 144, height: 88)).fill()
        NSGraphicsContext.restoreGraphicsState()
        color(accent).setFill()
        capsule(NSRect(x: x - 38, y: knob - 8, width: 76, height: 16)).fill()
    }
}

func png(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = NSAffineTransform()
    scale.scale(by: CGFloat(pixels) / 1024)
    scale.concat()
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try png(pixels: size).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    try png(pixels: size * 2).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try iconutil.run()
iconutil.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
guard iconutil.terminationStatus == 0 else { exit(1) }
print("Wrote Resources/AppIcon.icns")
