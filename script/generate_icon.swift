#!/usr/bin/env swift
import AppKit

// Generates Resources/Dicta.icns from the same "buddy" silhouette used for the
// menu-bar icon. The buddy geometry is authored in an 18x18 coordinate box (see
// Sources/Dicta/UI/MenuBarIcon.swift); here we render it filled in white on a
// rounded-rect gradient so it reads as a real app icon at every size.

let root = URL(fileURLWithPath: CommandLine.arguments.first ?? ".")
    .deletingLastPathComponent() // script/
    .deletingLastPathComponent() // repo root
let iconsetDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("Dicta-\(UUID().uuidString).iconset")
let outputICNS = root.appendingPathComponent("Resources/Dicta.icns")

try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

// Buddy paths in the 18x18 authoring space (top-left origin, y grows down).
func buddyDome() -> NSBezierPath {
    let dome = NSBezierPath()
    dome.move(to: NSPoint(x: 1.0, y: 13.6))
    dome.curve(to: NSPoint(x: 9.2, y: 3.0), controlPoint1: NSPoint(x: 1.4, y: 7.2), controlPoint2: NSPoint(x: 5.0, y: 3.0))
    dome.curve(to: NSPoint(x: 17.0, y: 13.6), controlPoint1: NSPoint(x: 13.6, y: 3.0), controlPoint2: NSPoint(x: 16.6, y: 7.2))
    dome.curve(to: NSPoint(x: 15.2, y: 15.6), controlPoint1: NSPoint(x: 17.1, y: 14.8), controlPoint2: NSPoint(x: 16.3, y: 15.6))
    dome.line(to: NSPoint(x: 2.9, y: 15.6))
    dome.curve(to: NSPoint(x: 1.0, y: 13.6), controlPoint1: NSPoint(x: 1.8, y: 15.6), controlPoint2: NSPoint(x: 0.9, y: 14.8))
    dome.close()
    return dome
}

func buddyEyes() -> NSBezierPath {
    let eyes = NSBezierPath()
    eyes.lineCapStyle = .round
    eyes.move(to: NSPoint(x: 7.2, y: 6.0))
    eyes.curve(to: NSPoint(x: 6.7, y: 10.2), controlPoint1: NSPoint(x: 6.5, y: 7.3), controlPoint2: NSPoint(x: 6.5, y: 8.9))
    eyes.move(to: NSPoint(x: 11.4, y: 5.6))
    eyes.curve(to: NSPoint(x: 10.9, y: 9.8), controlPoint1: NSPoint(x: 10.7, y: 6.9), controlPoint2: NSPoint(x: 10.7, y: 8.5))
    return eyes
}

func render(size: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx

    // Rounded-rect (squircle-ish) background with a small transparent margin,
    // matching the modern macOS icon grid.
    let margin = size * 0.06
    let rect = NSRect(x: margin, y: margin, width: size - 2 * margin, height: size - 2 * margin)
    let corner = rect.width * 0.2237
    let bg = NSBezierPath(roundedRect: rect, xRadius: corner, yRadius: corner)
    bg.addClip()

    let top = NSColor(calibratedRed: 0.42, green: 0.47, blue: 0.95, alpha: 1.0)
    let bottom = NSColor(calibratedRed: 0.28, green: 0.32, blue: 0.78, alpha: 1.0)
    NSGradient(starting: top, ending: bottom)!.draw(in: rect, angle: -90)

    // Map the 18x18 buddy box into a centered region of the icon.
    let buddyScale = rect.width * 0.72 / 18.0
    let buddyW = 18.0 * buddyScale
    let drawn = NSAffineTransform()
    // Flip y (authoring space is top-left origin) and center.
    drawn.translateX(by: rect.midX - buddyW / 2, yBy: rect.midY + buddyW / 2)
    drawn.scaleX(by: buddyScale, yBy: -buddyScale)
    drawn.concat()

    NSColor.white.setFill()
    buddyDome().fill()

    // Eyes drawn in the background indigo so they read as slits on the white body.
    let eyes = buddyEyes()
    eyes.lineWidth = 1.7
    bottom.setStroke()
    eyes.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func write(_ rep: NSBitmapImageRep, _ name: String) throws {
    let data = rep.representation(using: .png, properties: [:])!
    try data.write(to: iconsetDir.appendingPathComponent(name))
}

// Standard iconset entries.
let specs: [(Int, String)] = [
    (16, "icon_16x16.png"), (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"), (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"), (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"), (1024, "icon_512x512@2x.png"),
]
for (px, name) in specs {
    try write(render(size: CGFloat(px)), name)
}

// Compile to .icns via iconutil.
let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", outputICNS.path]
try proc.run()
proc.waitUntilExit()
try? FileManager.default.removeItem(at: iconsetDir)
guard proc.terminationStatus == 0 else {
    FileHandle.standardError.write("iconutil failed\n".data(using: .utf8)!)
    exit(1)
}
print("Wrote \(outputICNS.path)")
