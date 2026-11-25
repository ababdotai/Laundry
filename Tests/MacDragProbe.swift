// Developer-only interactive QA. Uses synthetic files and a separate, localhost-only Chrome profile.
import AppKit
import ApplicationServices

let args = Array(CommandLine.arguments.dropFirst())
func windows(_ pid: Int32) -> [CGRect] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]] ?? []
    return list.compactMap { w in
        guard w[kCGWindowOwnerPID as String] as? Int32 == pid,
              w[kCGWindowLayer as String] as? Int ?? 999 < 20,
              let d = w[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: d)
    }.filter { $0.width > 90 && $0.height > 70 }
}
func mouse(_ type: CGEventType, _ point: CGPoint) {
    let event = CGEvent(mouseEventSource: nil,
                        mouseType: type, mouseCursorPosition: point, mouseButton: .left)!
    event.post(tap: .cghidEventTap)
}
func glide(_ a: CGPoint, _ b: CGPoint, _ type: CGEventType = .leftMouseDragged) {
    for i in 1...24 {
        let n = CGFloat(i)/24
        mouse(type, CGPoint(x: a.x+(b.x-a.x)*n,y: a.y+(b.y-a.y)*n))
        Thread.sleep(forTimeInterval: 0.022)
    }
}
func attr(_ node: AXUIElement, _ key: String) -> AnyObject? {
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(node, key as CFString, &value)
    return value
}
func nodes(_ root: AXUIElement, _ depth: Int = 0) -> [AXUIElement] {
    guard depth < 12 else { return [] }
    return [root] + ((attr(root, kAXChildrenAttribute) as? [AXUIElement]) ?? []).flatMap { nodes($0, depth+1) }
}
final class Source: NSView, NSDraggingSource {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemTeal.setFill(); bounds.fill()
        NSAttributedString(string: "Laundry QA fixture", attributes: [.foregroundColor: NSColor.white,
                              .font: NSFont.systemFont(ofSize: 15)]).draw(at: NSPoint(x: 8, y: 30))
    }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {
        let items = args.dropFirst().map { raw -> NSDraggingItem in
            let url = URL(fileURLWithPath: raw)
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            item.setDraggingFrame(NSRect(x: 12,y: 12,width: 32,height: 32), contents: NSWorkspace.shared.icon(forFile: url.path))
            return item
        }
        beginDraggingSession(with: items, event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}

switch args.first {
case "source":
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let frame = NSScreen.main!.visibleFrame
    let panel = NSPanel(contentRect: NSRect(x: frame.maxX-180,y: frame.minY+60,width: 165,height: 84),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = .floating; panel.hidesOnDeactivate = false
    panel.contentView = Source()
    panel.orderFrontRegardless()
    app.run()
case "focus":
    let target = NSRunningApplication(processIdentifier: Int32(args[1])!)!
    target.activate(options: [])
case "owner":
    let p = CGPoint(x: Int(args[1])!, y: Int(args[2])!)
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as? [[String: Any]] ?? []
    for w in list {
        guard let layer = w[kCGWindowLayer as String] as? Int, (0...8).contains(layer),
              let box = w[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: box),
              rect.contains(p), let pid = w[kCGWindowOwnerPID as String] as? Int else { continue }
        print(pid)
        break
    }
case "windows":
    for r in windows(Int32(args[1])!) { print(Int(r.minX), Int(r.minY), Int(r.width), Int(r.height)) }
case "status", "status-point":
    let app = AXUIElementCreateApplication(Int32(args[1])!)
    let root = attr(app, kAXExtrasMenuBarAttribute).map { $0 as! AXUIElement } ?? app
    guard let button = nodes(root).first(where: {
        attr($0, kAXRoleAttribute) as? String == kAXMenuBarItemRole &&
        (["文件洗衣机", "Laundry"].contains(attr($0, kAXDescriptionAttribute) as? String ?? "")
         || attr($0, kAXIdentifierAttribute) as? String == "laundry-status")
    }) else { exit(2) }
    if args[0] == "status" {
        exit(AXUIElementPerformAction(button, kAXPressAction as CFString) == .success ? 0 : 2)
    }
    guard let v = attr(button, kAXPositionAttribute), let s = attr(button, kAXSizeAttribute) else { exit(2) }
    var p = CGPoint.zero, size = CGSize.zero
    AXValueGetValue(v as! AXValue, .cgPoint, &p)
    AXValueGetValue(s as! AXValue, .cgSize, &size)
    print(Int(p.x+size.width/2), Int(p.y+size.height/2))
case "ax", "press", "point":
    let app = AXUIElementCreateApplication(Int32(args[1])!)
    let elements = nodes(app)
    for item in elements {
        let fields = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXIdentifierAttribute].map { attr(item, $0) as? String ?? "" }
        if args[0] == "ax" { print(fields.joined(separator: " | ")) }
        else if fields.dropFirst().contains(where: { $0.contains(args[2]) }) {
            if args[0] == "press", AXUIElementPerformAction(item, kAXPressAction as CFString) == .success { exit(0) }
            if args[0] == "point", let v = attr(item, kAXPositionAttribute), let s = attr(item, kAXSizeAttribute) {
                var p = CGPoint.zero, size = CGSize.zero
                AXValueGetValue(v as! AXValue, .cgPoint, &p); AXValueGetValue(s as! AXValue, .cgSize, &size)
                print(Int(p.x+size.width/2), Int(p.y+size.height/2)); exit(0)
            }
        }
    }
    if args[0] != "ax" { exit(2) }
case "begin", "move", "end", "cancel", "click":
    if args[0] == "cancel" {
        guard NSEvent.pressedMouseButtons & 1 != 0 else { exit(0) }
        let ev = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: true)!
        ev.post(tap: .cghidEventTap)
        CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: false)!.post(tap: .cghidEventTap)
        mouse(.leftMouseUp, CGEvent(source: nil)!.location)
        Thread.sleep(forTimeInterval: 0.12)
        exit(0)
    }
    let p = CGPoint(x: Int(args[1])!, y: Int(args[2])!)
    if args[0] == "begin" {
        mouse(.mouseMoved, p); Thread.sleep(forTimeInterval: 0.10); mouse(.leftMouseDown, p)
        Thread.sleep(forTimeInterval: 0.15); glide(p, CGPoint(x: p.x+12, y: p.y))
    } else if args[0] == "move" { glide(CGEvent(source: nil)!.location, p) }
    else if args[0] == "click" { mouse(.mouseMoved,p); mouse(.leftMouseDown,p); mouse(.leftMouseUp,p) }
    else { mouse(.leftMouseUp, p) }
    Thread.sleep(forTimeInterval: 0.12)
default: exit(2)
}
