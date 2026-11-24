import AppKit

struct TargetWindow {
    let bounds: CGRect
    let pid: pid_t
    let layer: Int
    let alpha: Double
}

enum TargetResolver {
    static func owner(at point: CGPoint, windows: [TargetWindow], ownPID: pid_t) -> pid_t? {
        windows.first { (0...Int(NSWindow.Level.modalPanel.rawValue)).contains($0.layer) && $0.alpha > 0.01 && $0.pid != ownPID && $0.bounds.contains(point) }?.pid
    }

    static func bundle(atQuartzPoint point: CGPoint) -> String? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        let windows = list.compactMap { entry -> TargetWindow? in
            guard let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  let pid = entry[kCGWindowOwnerPID as String] as? Int32,
                  let layer = entry[kCGWindowLayer as String] as? Int else { return nil }
            return TargetWindow(bounds: rect, pid: pid, layer: layer, alpha: entry[kCGWindowAlpha as String] as? Double ?? 1)
        }
        guard let pid = owner(at: point, windows: windows, ownPID: getpid()) else { return nil }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
    }
}

// The pressed-button + drag pasteboard changeCount monitor derives from Ledge (MIT).
// Resolve the window under the pointer only during a confirmed file URL drag.
final class DragMonitor {
    let pasteboard = NSPasteboard(name: .drag)
    var lastCount: Int
    var active = false
    var internalDrag = false
    var timer: Timer?
    var onHover: ((String?) -> Void)?
    var onEnd: (() -> Void)?
    init() { lastCount = pasteboard.changeCount }
    func start() {
        let timer = Timer(timeInterval: 0.10, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = 0.025
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    func tick() {
        if NSEvent.pressedMouseButtons & 1 == 0 {
            if active { onEnd?() }
            active = false
            lastCount = pasteboard.changeCount
            return
        }
        guard !internalDrag else { return }
        if !active, pasteboard.changeCount != lastCount, pasteboard.types?.contains(.fileURL) == true {
            active = true
            lastCount = pasteboard.changeCount
        }
        if active, let pt = CGEvent(source: nil)?.location {
            onHover?(TargetResolver.bundle(atQuartzPoint: pt))
        }
    }
}
