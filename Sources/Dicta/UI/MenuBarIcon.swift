import AppKit

/// The menu-bar "buddy": a squat dome with two eye slits, drawn as a vector
/// template image so macOS recolors it for light/dark menu bars. The eyes are
/// erased to transparency rather than drawn, so the menu bar shows through.
enum MenuBarIcon {
    static let buddy: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let dome = NSBezierPath()
            dome.move(to: NSPoint(x: 1.0, y: 13.6))
            dome.curve(
                to: NSPoint(x: 9.2, y: 3.0),
                controlPoint1: NSPoint(x: 1.4, y: 7.2),
                controlPoint2: NSPoint(x: 5.0, y: 3.0)
            )
            dome.curve(
                to: NSPoint(x: 17.0, y: 13.6),
                controlPoint1: NSPoint(x: 13.6, y: 3.0),
                controlPoint2: NSPoint(x: 16.6, y: 7.2)
            )
            dome.curve(
                to: NSPoint(x: 15.2, y: 15.6),
                controlPoint1: NSPoint(x: 17.1, y: 14.8),
                controlPoint2: NSPoint(x: 16.3, y: 15.6)
            )
            dome.line(to: NSPoint(x: 2.9, y: 15.6))
            dome.curve(
                to: NSPoint(x: 1.0, y: 13.6),
                controlPoint1: NSPoint(x: 1.8, y: 15.6),
                controlPoint2: NSPoint(x: 0.9, y: 14.8)
            )
            dome.close()
            NSColor.black.setFill()
            dome.fill()

            NSGraphicsContext.current?.cgContext.setBlendMode(.destinationOut)
            let eyes = NSBezierPath()
            eyes.lineWidth = 1.7
            eyes.lineCapStyle = .round
            eyes.move(to: NSPoint(x: 7.2, y: 6.0))
            eyes.curve(
                to: NSPoint(x: 6.7, y: 10.2),
                controlPoint1: NSPoint(x: 6.5, y: 7.3),
                controlPoint2: NSPoint(x: 6.5, y: 8.9)
            )
            eyes.move(to: NSPoint(x: 11.4, y: 5.6))
            eyes.curve(
                to: NSPoint(x: 10.9, y: 9.8),
                controlPoint1: NSPoint(x: 10.7, y: 6.9),
                controlPoint2: NSPoint(x: 10.7, y: 8.5)
            )
            NSColor.black.setStroke()
            eyes.stroke()
            NSGraphicsContext.current?.cgContext.setBlendMode(.normal)
            return true
        }
        image.isTemplate = true
        return image
    }()
}
