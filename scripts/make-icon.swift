// Renders Resources/AppIcon.icns. Run: swift scripts/make-icon.swift
import AppKit

func render(_ px: Int) -> Data {
    let size = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // Standard macOS icon grid: 824/1024 body, corner radius ~185/1024.
    let inset = size * 100 / 1024
    let body = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let path = NSBezierPath(roundedRect: body, xRadius: size * 185 / 1024, yRadius: size * 185 / 1024)

    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = size * 0.02
    shadow.shadowOffset = NSSize(width: 0, height: -size * 0.01)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    NSColor.black.setFill(); path.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(colors: [NSColor(red: 0.36, green: 0.27, blue: 0.95, alpha: 1),
                        NSColor(red: 0.85, green: 0.30, blue: 0.75, alpha: 1)])!
        .draw(in: path, angle: -60)

    // Three slider tracks with knobs at different heights.
    let trackW = body.width * 0.075
    let trackH = body.height * 0.56
    let knob = body.width * 0.17
    let levels: [CGFloat] = [0.75, 0.35, 0.58]
    for (i, level) in levels.enumerated() {
        let cx = body.midX + CGFloat(i - 1) * body.width * 0.25
        let bottom = body.midY - trackH / 2
        let track = NSRect(x: cx - trackW / 2, y: bottom, width: trackW, height: trackH)
        NSColor.white.withAlphaComponent(0.35).setFill()
        NSBezierPath(roundedRect: track, xRadius: trackW / 2, yRadius: trackW / 2).fill()
        let filled = NSRect(x: track.minX, y: bottom, width: trackW, height: trackH * level)
        NSColor.white.withAlphaComponent(0.9).setFill()
        NSBezierPath(roundedRect: filled, xRadius: trackW / 2, yRadius: trackW / 2).fill()
        let k = NSRect(x: cx - knob / 2, y: bottom + trackH * level - knob / 2, width: knob, height: knob)
        NSGraphicsContext.saveGraphicsState()
        let ks = NSShadow(); ks.shadowColor = NSColor.black.withAlphaComponent(0.25)
        ks.shadowBlurRadius = size * 0.015; ks.shadowOffset = NSSize(width: 0, height: -size * 0.006); ks.set()
        NSColor.white.setFill(); NSBezierPath(ovalIn: k).fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try! render(1024).write(to: root.appendingPathComponent("docs/icon.png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path]
try! p.run(); p.waitUntilExit()
print(p.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns and docs/icon.png" : "iconutil failed")
