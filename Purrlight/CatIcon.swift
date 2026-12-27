import AppKit

/// Original Purrlight artwork. Both states use the same canvas and status-item width.
/// Resting eyes become bright, open eyes while Keep Awake is running.
enum CatIcon {
    static let canvasSize = NSSize(width: 18, height: 18)

    static func image(plump: Bool, colored: Bool = false) -> NSImage {
        let image = NSImage(size: canvasSize, flipped: false) { _ in
            (colored ? NSColor.systemOrange : NSColor.black).setFill()
            let face = NSBezierPath()
            face.move(to: NSPoint(x: 2, y: 9))
            face.line(to: NSPoint(x: 2, y: 16))
            face.curve(to: NSPoint(x: 6.3, y: 13.7), controlPoint1: NSPoint(x: 2, y: 17.2), controlPoint2: NSPoint(x: 5.3, y: 14.4))
            face.curve(to: NSPoint(x: 11.7, y: 13.7), controlPoint1: NSPoint(x: 8, y: 14.3), controlPoint2: NSPoint(x: 10, y: 14.3))
            face.curve(to: NSPoint(x: 16, y: 16), controlPoint1: NSPoint(x: 12.7, y: 14.4), controlPoint2: NSPoint(x: 16, y: 17.2))
            face.line(to: NSPoint(x: 16, y: 9))
            face.curve(to: NSPoint(x: 9, y: 2), controlPoint1: NSPoint(x: plump ? 18 : 16, y: 3), controlPoint2: NSPoint(x: 13, y: 2))
            face.curve(to: NSPoint(x: 2, y: 9), controlPoint1: NSPoint(x: 5, y: 2), controlPoint2: NSPoint(x: plump ? 0 : 2, y: 3))
            face.close(); face.fill()
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.compositingOperation = .clear
            for x: CGFloat in [5.5, 11] {
                if plump {
                    NSBezierPath(ovalIn: NSRect(x: x, y: 8, width: 1.8, height: 2.6)).fill()
                } else {
                    let eye = NSBezierPath()
                    eye.lineWidth = 1.2; eye.lineCapStyle = .round
                    eye.move(to: NSPoint(x: x - 0.4, y: 9))
                    eye.curve(to: NSPoint(x: x + 2, y: 9), controlPoint1: NSPoint(x: x + 0.3, y: 8), controlPoint2: NSPoint(x: x + 1.3, y: 8))
                    eye.stroke()
                }
            }
            let nose = NSBezierPath()
            nose.move(to: NSPoint(x: 8, y: 6.7)); nose.line(to: NSPoint(x: 10, y: 6.7))
            nose.line(to: NSPoint(x: 9, y: 5.7)); nose.close(); nose.fill()
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        image.isTemplate = !colored
        return image
    }
}
