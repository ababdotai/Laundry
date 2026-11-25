import XCTest
import AppKit
import PDFKit
@testable import Laundry

final class TargetTests: XCTestCase {
    let r = CGRect(x: -900, y: -400, width: 400, height: 600)
    let p = CGPoint(x: -710, y: -103)
    func window(_ pid: Int32, _ layer: Int = 0, _ alpha: Double = 1) -> TargetWindow {
        TargetWindow(bounds: r, pid: pid, layer: layer, alpha: alpha)
    }
    func testSupportedSystemLanguagesAndManualOverrides() {
        XCTAssertTrue(AppLanguage.system.usesChinese(preferences: ["ja-JP", "zh-Hant-TW", "en-US"]))
        XCTAssertFalse(AppLanguage.system.usesChinese(preferences: ["en-GB", "zh-Hans"]))
        XCTAssertFalse(AppLanguage.system.usesChinese(preferences: ["fr-FR"]))
        XCTAssertTrue(AppLanguage.chinese.usesChinese(preferences: ["en"]))
        XCTAssertFalse(AppLanguage.english.usesChinese(preferences: ["zh"]))
    }

    func testOccludingUnlistedAppWins() {
        XCTAssertEqual(TargetResolver.owner(at: p, windows: [window(7), window(5)], ownPID: 1), 7)
    }
    func testOverlaysOwnPanelAndTransparentWindows() {
        XCTAssertEqual(TargetResolver.owner(at: p, windows: [window(3, 18), window(1), window(6, 0, 0), window(5)], ownPID: 1), 5)
    }
    func testAnotherAppsFloatingPanelOccludesBrowser() {
        XCTAssertEqual(TargetResolver.owner(at: p, windows: [window(8, 3), window(5)], ownPID: 1), 8)
    }
    func testMixedPDFPlaceholdersInAdjacentLines() throws {
        let text = "联系人： [PERSON_1]\n电话： [PHONE_2]\n编号用于检查排版。"
        let read = try LocalPDF.extract(LocalPDF.render([text])).joined()
        XCTAssertEqual(read.filter { !$0.isWhitespace }, text.filter { !$0.isWhitespace })
    }
    func testOutsideAllWindows() {
        XCTAssertNil(TargetResolver.owner(at: .zero, windows: [window(5)], ownPID: 1))
    }
    func testNativeMultiFileURLsRoundTripThroughPasteboard() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let urls = ["Laundry-01.txt", "Laundry-02.md"].map { URL(fileURLWithPath: "/tmp/" + $0) }
        let delivery = Delivery()
        delivery.urls = urls
        let items = delivery.draggingItems(at: NSPoint(x: 11, y: 22))
        XCTAssertEqual(items.count, 2)
        let writers = try items.map { try XCTUnwrap($0.item as? NSPasteboardWriting) }
        XCTAssertTrue(board.writeObjects(writers))
        XCTAssertEqual(Landing.files(board), urls)
        board.clearContents()
        board.setString("just some text", forType: .string)
        XCTAssertNil(Landing.files(board))
    }
    func testPDFChineseRoundtrip() throws {
        let text = "Laundry 测试张三\ncontact@example.test and 12345"
        let decoded = try LocalPDF.extract(LocalPDF.render([text]))
        XCTAssertEqual(decoded.joined().filter { !$0.isWhitespace }, text.filter { !$0.isWhitespace })
    }
    func testRebuiltPDFDropsOriginalMetadataAndAnnotations() throws {
        let input = try XCTUnwrap(PDFDocument(data: LocalPDF.render(["Public text."])))
        input.documentAttributes = [PDFDocumentAttribute.authorAttribute: "Private Fixture Author"]
        let note = PDFAnnotation(bounds: NSRect(x: 80, y: 80, width: 30, height: 30), forType: .text, withProperties: nil)
        note.contents = "Private fixture annotation"
        try XCTUnwrap(input.page(at: 0)).addAnnotation(note)
        let original = try XCTUnwrap(input.dataRepresentation())
        let rebuilt = try XCTUnwrap(PDFDocument(data: LocalPDF.render(LocalPDF.extract(original))))
        XCTAssertEqual(rebuilt.page(at: 0)?.annotations.count, 0)
        XCTAssertNotEqual(rebuilt.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String, "Private Fixture Author")
        XCTAssertEqual(rebuilt.page(at: 0)?.string, "Public text.")
    }
    func testPDFRejectsBlankPageAndInvalidBytes() throws {
        XCTAssertThrowsError(try LocalPDF.extract(LocalPDF.render(["hello", " "])))
        XCTAssertThrowsError(try LocalPDF.extract(Data("no".utf8)))
    }
}
