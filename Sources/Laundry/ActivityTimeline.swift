import AppKit
import SwiftUI

enum ActivityNodeState {
    case complete, inProgress, failed

    init(_ event: EngineEvent) {
        switch event.stage ?? event.type {
        case "error": self = .failed
        case "reading", "loading", "scanning", "wash": self = .inProgress
        default: self = .complete
        }
    }

    var color: NSColor {
        switch self {
        case .complete: return .systemGreen
        case .inProgress: return .systemBlue
        case .failed: return .systemRed
        }
    }

    func label(chinese: Bool) -> String {
        switch self {
        case .complete: return chinese ? "已完成" : "Completed"
        case .inProgress: return chinese ? "进行中" : "In progress"
        case .failed: return chinese ? "失败" : "Failed"
        }
    }
}

struct ActivityTimeline: NSViewRepresentable {
    @ObservedObject var session: Session

    func makeNSView(context: Context) -> TimelineScrollView { TimelineScrollView() }

    func updateNSView(_ view: TimelineScrollView, context: Context) {
        view.update(from: session)
    }
}

final class TimelineScrollView: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private var rows: [TimelineItem] = []
    private var activeRow: Int?
    private var chinese: Bool?
    private var measuredWidth: CGFloat = 0
    private var heights: [Int: CGFloat] = [:]
    private var liveScroll = false
    private var initiallyAtBottom = true

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        hasHorizontalScroller = false
        autohidesScrollers = true
        updateScrollerContrast()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(updateScrollerContrast),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        table.style = .plain
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("activity"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        documentView = table
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(beginScroll), name: NSScrollView.willStartLiveScrollNotification, object: self)
        center.addObserver(self, selector: #selector(endScroll), name: NSScrollView.didEndLiveScrollNotification, object: self)
    }
    required init?(coder: NSCoder) { nil }

    @objc private func updateScrollerContrast() {
        verticalScroller?.alphaValue = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 1 : 0.65
    }

    @objc private func beginScroll() { liveScroll = true; initiallyAtBottom = false }
    @objc private func endScroll() { liveScroll = false }

    override func layout() {
        super.layout()
        if initiallyAtBottom, window != nil, contentSize.height > 0, !rows.isEmpty {
            initiallyAtBottom = false
            table.scrollRowToVisible(rows.count - 1)
        }
    }

    func update(from session: Session) {
        let entries = session.activity
        let sameBatch = !rows.isEmpty && rows.first?.id == entries.first?.id
        let appending = sameBatch && chinese == session.chinese && entries.count >= rows.count
        if appending && entries.count == rows.count { return }

        // Read the old viewport before changing the document height. Wheel, trackpad,
        // keyboard and scrollbar users retain their position while reading history.
        let nearBottom = table.bounds.maxY - documentVisibleRect.maxY <= 3
        let follow = !liveScroll && (!sameBatch || nearBottom)
        let start = appending ? rows.count : 0
        var changedRows = IndexSet()
        if appending { changedRows.insert(start - 1) }
        if !appending {
            rows.removeAll(keepingCapacity: true)
            heights.removeAll(keepingCapacity: true)
            activeRow = nil
        }
        if chinese != session.chinese {
            table.setAccessibilityLabel(session.tr("处理时间轴", "Processing timeline"))
            chinese = session.chinese
        }
        for i in start..<entries.count {
            let entry = entries[i]
            // A verified file completes one copy. The batch is still being written until ready.
            if let activeRow, entries[activeRow].event.type != "wash" || ["ready", "error"].contains(entry.event.type) {
                rows[activeRow].state = entry.event.type == "error" ? .failed : .complete
                if activeRow < start { changedRows.insert(activeRow) }
                self.activeRow = nil
            }
            let item = TimelineItem(entry, session: session)
            rows.append(item)
            if item.state == .inProgress { activeRow = i }
        }
        if appending {
            table.noteNumberOfRowsChanged()
            for row in changedRows {
                if let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? TimelineCell {
                    cell.configure(rows[row], first: row == 0, last: false)
                }
            }
        } else {
            table.reloadData()
        }
        if follow && !rows.isEmpty { table.scrollRowToVisible(rows.count - 1) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        let width = tableView.tableColumns[0].width
        if measuredWidth != width {
            heights.removeAll(keepingCapacity: true)
            measuredWidth = width
        }
        if let height = heights[row] { return height }
        let height = rows[row].height(for: width)
        heights[row] = height
        return height
    }

    func tableViewColumnDidResize(_ notification: Notification) {
        if !rows.isEmpty { table.noteHeightOfRows(withIndexesChanged: IndexSet(rows.indices)) }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("timeline-node")
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? TimelineCell ?? TimelineCell()
        cell.identifier = id
        cell.configure(rows[row], first: row == 0, last: row == rows.count - 1)
        return cell
    }
}

private struct TimelineItem {
    static let textInset: CGFloat = 34
    static let trailingInset: CGFloat = 16
    static let titleFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
    static let detailFont = NSFont.systemFont(ofSize: 11)
    static let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
    let id: UUID
    let title: String
    let detail: String
    let time: String
    let symbol: String
    let chinese: Bool
    var state: ActivityNodeState

    init(_ entry: ActivityEntry, session: Session) {
        let value = entry.presentation(in: session)
        id = entry.id
        title = value.title
        detail = value.detail
        time = String(format: "+%.1f s", entry.elapsed)
        symbol = value.symbol
        chinese = session.chinese
        state = ActivityNodeState(entry.event)
    }

    func height(for width: CGFloat) -> CGFloat {
        let room = max(1, width - Self.textInset - Self.trailingInset)
        let bounds = (detail as NSString).boundingRect(with: NSSize(width: room, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: Self.detailFont])
        return 24 + ceil(bounds.height) + 12
    }
}

private final class TimelineCell: NSTableCellView {
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let time = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private var state = ActivityNodeState.complete
    private var isFirst = false
    private var isLast = false
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        title.font = TimelineItem.titleFont
        title.lineBreakMode = .byTruncatingTail
        detail.font = TimelineItem.detailFont
        detail.textColor = .secondaryLabelColor
        time.font = TimelineItem.timeFont
        time.textColor = .secondaryLabelColor
        time.alignment = .right
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)
        for view in [title, detail, time, icon] { addSubview(view) }
    }
    required init?(coder: NSCoder) { nil }

    func configure(_ item: TimelineItem, first: Bool, last: Bool) {
        isFirst = first
        isLast = last
        state = item.state
        title.stringValue = item.title
        detail.stringValue = item.detail
        time.stringValue = item.time
        icon.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
        icon.contentTintColor = state == .inProgress ? .white : state.color
        title.setAccessibilityLabel(item.title + " · " + state.label(chinese: item.chinese))
        needsDisplay = true
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let x = TimelineItem.textInset
        let width = max(0, bounds.width - x - TimelineItem.trailingInset)
        let timeWidth = ceil(time.intrinsicContentSize.width)
        icon.frame = NSRect(x: 5, y: 6, width: 14, height: 14)
        title.frame = NSRect(x: x, y: 4, width: max(0, width - timeWidth - 5), height: 17)
        time.frame = NSRect(x: x + width - timeWidth, y: 5, width: timeWidth, height: 16)
        detail.frame = NSRect(x: x, y: 24, width: width, height: max(0, bounds.height - 24))
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let center: CGFloat = 13
        NSColor.systemGreen.withAlphaComponent(0.48).setFill()
        if !isFirst { NSRect(x: 11.5, y: 0, width: 1, height: center - 10).fill() }
        if !isLast { NSRect(x: 11.5, y: center + 10, width: 1, height: max(0, bounds.height - center - 10)).fill() }
        let node = NSBezierPath(ovalIn: NSRect(x: 1.5, y: center - 10.5, width: 21, height: 21))
        state.color.withAlphaComponent(state == .inProgress ? 1 : 0.12).setFill()
        node.fill()
        state.color.withAlphaComponent(isLast ? 0.95 : 0.55).setStroke()
        node.lineWidth = isLast ? 1.5 : 1
        node.stroke()
    }
}
