import SwiftUI
import AppKit

enum DropIssue: Equatable {
    case format(String), contents(String), folder, count

    func text(in s: Session) -> String {
        switch self {
        case .contents(let reason): return s.errorText(reason)
        case .folder: return s.tr("暂不支持文件夹，请拖入其中的文件。", "Folders aren’t supported. Drop the files inside instead.")
        case .count: return s.tr("每次可拖入 1–16 个文件。", "Drop between 1 and 16 files at once.")
        case .format(let ext):
            if let modern = ["doc": "DOCX", "docm": "DOCX", "xls": "XLSX", "xlsm": "XLSX", "xlsb": "XLSX", "ppt": "PPTX", "pptm": "PPTX"][ext] {
                return s.tr("暂不支持 .\(ext)，请在 Office 中另存为 \(modern) 后再拖入。", ".\(ext) isn’t supported. Save it as \(modern) in Office and drop it again.")
            }
            return ext.isEmpty ? s.tr("不支持这种文件格式。", "This file format isn’t supported.")
                               : s.tr("暂不支持 .\(ext) 文件。", ".\(ext) files aren’t supported.")
        }
    }
}

enum Landing {
    static let office: Set<String> = ["docx", "xlsx", "pptx"]
    private static let supported = office.union(["txt", "md", "markdown", "csv", "json", "pdf"])

    static func issue(for urls: [URL]) -> DropIssue? {
        if !(1...16).contains(urls.count) { return .count }
        for url in urls {
            if url.hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { return .folder }
            let ext = url.pathExtension.lowercased()
            if !supported.contains(ext) { return .format(String(ext.prefix(24))) }
        }
        return nil
    }

    static func files(_ pasteboard: NSPasteboard) -> [URL]? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !urls.isEmpty else { return nil }
        return urls
    }

}

final class PanelHost: NSHostingView<PanelView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var gesture: (sequence: Int, change: Int)?
    private var rejected: DropIssue?
    private var notified = false

    func operation(for board: NSPasteboard, sequence: Int) -> NSDragOperation {
        let s = rootView.s
        if gesture?.sequence != sequence || gesture?.change != board.changeCount {
            guard let urls = Landing.files(board) else {
                s.endDropHover()
                return []
            }
            gesture = (sequence, board.changeCount)
            rejected = Landing.issue(for: urls)
            notified = false
        }
        if let rejected {
            s.rejectDrop(rejected, shake: !notified)
            notified = true
            return []
        }
        s.clearDropIssue()
        guard s.phase == .idle else { return [] }
        if !s.isDropTarget { s.isDropTarget = true }
        return .copy
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { operation(for: sender.draggingPasteboard, sequence: sender.draggingSequenceNumber) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { operation(for: sender.draggingPasteboard, sequence: sender.draggingSequenceNumber) }
    override func draggingExited(_ sender: NSDraggingInfo?) { rootView.s.endDropHover() }
    override func draggingEnded(_ sender: NSDraggingInfo) { rootView.s.endDropHover() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let s = rootView.s
        guard s.phase == .idle, let urls = Landing.files(sender.draggingPasteboard) else { return false }
        guard s.scan(urls, shakeOnRejection: !notified) else {
            s.endDropHover()
            return false
        }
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
