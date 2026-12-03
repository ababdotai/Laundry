import AppKit
import XCTest
@testable import Laundry

final class OfficeDropTests: XCTestCase {
    @MainActor func testMixedDragRejectsOnceAndNextSupportedDragIsAccepted() throws {
        let s = Session()
        let host = PanelHost(rootView: PanelView(s: s))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let word = URL(fileURLWithPath: "/tmp/brief.DOCX")
        let image = URL(fileURLWithPath: "/tmp/cover.png")
        var shakes = 0
        s.onReject = { _ in shakes += 1 }
        XCTAssertTrue(board.writeObjects([word as NSURL, image as NSURL]))
        XCTAssertEqual(host.operation(for: board, sequence: 1), [])
        XCTAssertEqual(host.operation(for: board, sequence: 1), [])
        XCTAssertFalse(s.scan([word, image], shakeOnRejection: false))
        XCTAssertEqual(s.dropIssue, .format("png"))
        XCTAssertTrue(s.dropIssue!.text(in: s).contains(".png"))
        XCTAssertEqual(shakes, 1)
        XCTAssertEqual(s.phase, .idle)
        XCTAssertTrue(s.inputNames.isEmpty)
        XCTAssertTrue(s.activity.isEmpty)
        s.endDropHover()
        XCTAssertFalse(s.isDropTarget)
        XCTAssertNotNil(s.dropIssue)
        board.clearContents()
        XCTAssertTrue(board.writeObjects([word as NSURL]))
        XCTAssertEqual(host.operation(for: board, sequence: 2), .copy)
        XCTAssertTrue(s.isDropTarget)
        XCTAssertNil(s.dropIssue)
        s.phase = .ready
        board.clearContents()
        XCTAssertTrue(board.writeObjects([image as NSURL]))
        XCTAssertEqual(host.operation(for: board, sequence: 3), [])
        XCTAssertEqual(s.phase, .ready)
        XCTAssertEqual(s.dropIssue, .format("png"))
        XCTAssertEqual(shakes, 2)
    }

    func testOfficeExtensionsAndDirectoryDisguisedAsWord() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let dir = root.appendingPathComponent("sample.docx")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertEqual(Landing.issue(for: [dir]), .folder)
        for ext in ["docx", "XLSX", "PpTx", "pdf", "markdown", "csv", "json", "txt"] {
            XCTAssertNil(Landing.issue(for: [root.appendingPathComponent("file." + ext)]))
        }
        for ext in ["doc", "pptm", "zip", "xls", "xlsb"] {
            XCTAssertEqual(Landing.issue(for: [root.appendingPathComponent("file." + ext)]), .format(ext))
        }
    }

    @MainActor func testWindowShakesAndReturnsToItsOriginalPosition() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let window = WashPanel(contentRect: NSRect(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY,
                                                  width: 180, height: 80),
                               styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        let start = window.frame.origin
        window.rejectDrop("Unsupported file")
        var moved = false
        let deadline = Date().addingTimeInterval(0.5)
        while Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            moved = moved || window.frame.origin != start
        }
        XCTAssertEqual(moved, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        XCTAssertEqual(window.frame.origin, start)
    }
}
