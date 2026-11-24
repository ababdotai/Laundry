import AppKit

let directory = URL(fileURLWithPath: CommandLine.arguments[1])
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let size = base * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        let gc = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gc
        let ctx = gc.cgContext
        ctx.scaleBy(x: CGFloat(size)/128, y: CGFloat(size)/128)
        let tile = NSBezierPath(roundedRect: NSRect(x: 7, y: 7, width: 114, height: 114), xRadius: 26, yRadius: 26)
        NSGradient(starting: NSColor(srgbRed: 0.03, green: 0.38, blue: 0.39, alpha: 1),
                   ending: NSColor(srgbRed: 0.17, green: 0.65, blue: 0.59, alpha: 1))!.draw(in: tile, angle: 55)
        NSColor.white.setFill()
        NSBezierPath(roundedRect: NSRect(x: 31,y: 25,width: 66,height: 78),xRadius: 10,yRadius: 10).fill()
        NSColor(srgbRed: 0.09, green: 0.46, blue: 0.46, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 42,y: 34,width: 44,height: 44)).fill()
        NSBezierPath(roundedRect: NSRect(x: 41,y: 89,width: 16,height: 4),xRadius: 2,yRadius: 2).fill()
        NSBezierPath(ovalIn: NSRect(x: 80,y: 86,width: 8,height: 8)).fill()
        let wave = NSBezierPath()
        wave.move(to: NSPoint(x: 48,y: 55))
        wave.curve(to: NSPoint(x: 80,y: 56), controlPoint1: NSPoint(x: 60,y: 66), controlPoint2: NSPoint(x: 69,y: 45))
        wave.lineWidth = 3
        wave.lineCapStyle = .round
        NSColor.white.setStroke()
        wave.stroke()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(base)x\(base)"+(scale == 2 ? "@2x" : "")+".png"
        try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name))
    }
}
