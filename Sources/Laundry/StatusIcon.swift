import AppKit

enum StatusIcon {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { _ in
            let body = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 1.25, width: 17, height: 17.5),
                                    xRadius: 3, yRadius: 3)
            body.windingRule = .evenOdd
            body.appendOval(in: NSRect(x: 4, y: 15.5, width: 1.5, height: 1.5))
            body.appendOval(in: NSRect(x: 6.75, y: 15.5, width: 1.5, height: 1.5))
            body.appendRoundedRect(NSRect(x: 11.5, y: 15.5, width: 4.5, height: 1.5), xRadius: 0.75, yRadius: 0.75)
            let drumCenter = NSPoint(x: 10, y: 8.75)
            body.appendOval(in: NSRect(x: 4.25, y: 3, width: 11.5, height: 11.5))
            NSColor.black.setFill()
            body.fill()

            let water = NSBezierPath()
            water.appendArc(withCenter: drumCenter, radius: 4, startAngle: 180, endAngle: 360)
            water.curve(to: NSPoint(x: 6, y: 8.75),
                        controlPoint1: NSPoint(x: 11.25, y: 12.25), controlPoint2: NSPoint(x: 8.75, y: 6))
            water.close()
            water.fill()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
