import SwiftUI
import AppKit

enum Landing {
    static func files(_ pasteboard: NSPasteboard) -> [URL]? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !urls.isEmpty else { return nil }
        return urls
    }

}

final class PanelHost: NSHostingView<PanelView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepts = rootView.s.phase == .idle && sender.draggingPasteboard.types?.contains(.fileURL) == true
        if rootView.s.isDropTarget != accepts { rootView.s.isDropTarget = accepts }
        return accepts ? .copy : []
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { draggingEntered(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { rootView.s.isDropTarget = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { rootView.s.isDropTarget = false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        rootView.s.isDropTarget = false
        guard rootView.s.phase == .idle, let urls = Landing.files(sender.draggingPasteboard) else { return false }
        rootView.s.scan(urls)
        return true
    }
}

final class Delivery: NSView, NSDraggingSource {
    var urls = [URL]()
    var changed: ((Bool) -> Void)?
    var delivered: (() -> Void)?
    var down: NSPoint?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) { down = event.locationInWindow }
    override func mouseDragged(with event: NSEvent) {
        guard let p = down, hypot(p.x - event.locationInWindow.x, p.y - event.locationInWindow.y) >= 3,
              !urls.isEmpty else { return }
        down = nil
        let pos = convert(event.locationInWindow, from: nil)
        let items = draggingItems(at: pos)
        changed?(true)
        beginDraggingSession(with: items, event: event, source: self).animatesToStartingPositionsOnCancelOrFail = true
    }
    func draggingItems(at pos: NSPoint) -> [NSDraggingItem] {
        urls.map { url -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            item.setDraggingFrame(NSRect(x: pos.x-16, y: pos.y-16, width: 32, height: 32), contents: icon)
            return item
        }
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        changed?(false)
        if !operation.isEmpty { delivered?() }
    }
}

struct DragSurface: NSViewRepresentable {
    var session: Session
    func makeNSView(context: Context) -> Delivery { Delivery() }
    func updateNSView(_ view: Delivery, context: Context) {
        view.urls = session.files
        view.changed = session.onInternalDrag
        view.delivered = session.onDelivered
        view.setAccessibilityLabel(session.tr("拖出已检查的副本", "Drag checked copies"))
    }
}

struct WindowDragArea: NSViewRepresentable {
    let hint: String

    final class Handle: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.toolTip = hint }
}
