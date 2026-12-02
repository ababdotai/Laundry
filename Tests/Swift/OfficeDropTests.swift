import SwiftUI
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
        XCTAssertEqual(s.dropIssue!.text(in: s), s.tr(
            "文件类型不支持～\n当前支持：docx, xlsx, pptx, txt, md, csv, json, pdf",
            "Unsupported file type\nSupported: docx, xlsx, pptx, txt, md, csv, json, pdf"))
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

    @MainActor func testUnsupportedPackagePreservesTheDropTargetSize() throws {
        let package = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("Windows 11.pvm", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: package.deletingLastPathComponent()) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        XCTAssertTrue(board.writeObjects([package as NSURL]))
        let session = Session()
        let host = PanelHost(rootView: PanelView(s: session))
        let size = host.fittingSize
        XCTAssertEqual(host.operation(for: board, sequence: 42), [])
        XCTAssertEqual(session.dropIssue?.isUnsupportedType, true)
        XCTAssertEqual(session.phase, .idle)
        XCTAssertEqual(host.fittingSize, size)
    }

    @MainActor func testWindowShakesInTrackingModeDuringResizeAndReturnsToItsOriginalX() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let window = WashPanel(contentRect: NSRect(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY,
                                                  width: 180, height: 80),
                               styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        let start = window.frame.origin
        window.rejectDrop("Unsupported file")
        var offsets = [CGFloat]()
        let began = Date()
        var resized = false
        while Date().timeIntervalSince(began) < 0.75 {
            RunLoop.main.run(mode: .eventTracking, before: Date().addingTimeInterval(0.01))
            offsets.append(window.frame.minX - start.x)
            if !resized, Date().timeIntervalSince(began) >= 0.08 {
                var next = window.frame
                next.origin.y -= 12
                next.size.height += 12
                window.setFrame(next, display: true)
                resized = true
            }
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            XCTAssertTrue(offsets.allSatisfy { $0 == 0 })
        } else {
            XCTAssertGreaterThanOrEqual(offsets.max() ?? 0, 10)
            XCTAssertLessThanOrEqual(offsets.min() ?? 0, -10)
        }
        XCTAssertEqual(window.frame.origin, NSPoint(x: start.x, y: start.y - 12))
    }
}
