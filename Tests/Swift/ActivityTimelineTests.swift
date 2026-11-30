import SwiftUI
import XCTest
@testable import Laundry

final class ActivityTimelineTests: XCTestCase {
    @MainActor func testAppendingFollowsBottomAndPreservesReadingPosition() throws {
        let session = Session()
        session.inputNames = ["一份很长的会议记录与模型测试文件.md"]
        let view = TimelineScrollView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 290, height: 146),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        func append(_ stage: String) {
            session.activity.append(ActivityEntry(elapsed: Double(session.activity.count), event: EngineEvent(type: "progress", stage: stage, index: 1)))
        }
        for _ in 0..<35 { append("reading") }
        view.update(from: session)
        view.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(view.documentView as? NSTableView)
        XCTAssertEqual(table.numberOfRows, 35)
        let last = table.rect(ofRow: 34)
        XCTAssertGreaterThan(last.maxY, view.contentSize.height)
        XCTAssertEqual(view.documentVisibleRect.maxY, last.maxY, accuracy: 2)
        view.contentView.scroll(to: .init(x: 0, y: 110))
        view.reflectScrolledClipView(view.contentView)
        let reading = view.documentVisibleRect.minY
        XCTAssertGreaterThan(reading, 0)
        append("parsed")
        view.update(from: session)
        XCTAssertEqual(view.documentVisibleRect.minY, reading, accuracy: 1)
        table.scrollRowToVisible(35)
        append("verified")
        view.update(from: session)
        XCTAssertEqual(view.documentVisibleRect.maxY, table.rect(ofRow: 36).maxY, accuracy: 2)
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: view)
        let gestureStart = view.documentVisibleRect.minY
        append("matched")
        view.update(from: session)
        XCTAssertEqual(view.documentVisibleRect.minY, gestureStart, accuracy: 1)
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: view)
        session.activity.removeAll()
        view.update(from: session)
        XCTAssertEqual(table.numberOfRows, 0)
    }

    @MainActor func testMountedTimelineReceivesNewEntriesAndReplacesPreviousBatch() throws {
        let session = Session()
        session.inputNames = [String(repeating: "用于滚动测试的文件", count: 8) + ".md"]
        session.activity = [ActivityEntry(elapsed: 0, event: EngineEvent(type: "start"))]
        let host = NSHostingView(rootView: ActivityView(s: session).frame(width: 336, height: 266))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 336, height: 266),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        func table(in view: NSView) -> NSTableView? {
            if let t = view as? NSTableView { return t }
            return view.subviews.lazy.compactMap { table(in: $0) }.first
        }
        func updateLayout() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            host.layoutSubtreeIfNeeded()
        }
        updateLayout()
        let list = try XCTUnwrap(table(in: host))
        let scroll = try XCTUnwrap(list.enclosingScrollView)
        let viewportFrame = scroll.convert(scroll.bounds, to: host)
        XCTAssertEqual(host.bounds.maxX - viewportFrame.maxX, 3, accuracy: 0.5)

        func append(_ event: EngineEvent) {
            session.activity.append(ActivityEntry(elapsed: Double(session.activity.count), event: event))
            updateLayout()
        }
        func assertState(_ state: ActivityNodeState, row: Int, line: UInt = #line) throws {
            let cell = try XCTUnwrap(list.view(atColumn: 0, row: row, makeIfNecessary: true), line: line)
            let title = try XCTUnwrap(cell.subviews.compactMap { $0 as? NSTextField }.first, line: line)
            XCTAssertEqual(title.accessibilityLabel(), title.stringValue + " · " + state.label(chinese: session.chinese), line: line)
            let icon = try XCTUnwrap(cell.subviews.compactMap { $0 as? NSImageView }.first, line: line)
            XCTAssertEqual(icon.contentTintColor, state == .inProgress ? .white : state.color, line: line)
        }
        append(EngineEvent(type: "progress", stage: "scanning", index: 1))
        XCTAssertEqual(list.numberOfRows, 2)
        XCTAssertGreaterThan(list.rect(ofRow: 1).height, list.rect(ofRow: 0).height)
        try assertState(.complete, row: 0)
        try assertState(.inProgress, row: 1)
        append(EngineEvent(type: "progress", stage: "detected", index: 1))
        try assertState(.complete, row: 1)
        session.activity = [ActivityEntry(elapsed: 0, event: EngineEvent(type: "start"))]
        updateLayout()
        XCTAssertEqual(list.numberOfRows, 1)
        append(EngineEvent(type: "wash"))
        append(EngineEvent(type: "progress", stage: "verified", index: 1))
        try assertState(.inProgress, row: 1)
        try assertState(.complete, row: 2)
        append(EngineEvent(type: "ready"))
        try assertState(.complete, row: 1)
        try assertState(.complete, row: 3)
        append(EngineEvent(type: "progress", stage: "reading"))
        append(EngineEvent(type: "error"))
        try assertState(.failed, row: 4)
        try assertState(.failed, row: 5)
    }
}
