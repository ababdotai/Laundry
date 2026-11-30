import XCTest
@testable import Laundry

final class ComparisonTests: XCTestCase {
    private func diff(_ before: String, _ after: String) throws -> FileDiff {
        try FileDiff(ComparisonText(before: before, after: after))
    }

    func testInsertDeleteAlignmentAndNavigation() throws {
        let d = try diff("one\nremove\nkeep\ntail", "one\nkeep\ninsert\ntail")
        XCTAssertEqual(d.hunks, [1, 3])
        XCTAssertEqual(d.rows.map { $0.left?.number }, [1, 2, 3, nil, 4])
        XCTAssertEqual(d.rows.map { $0.right?.number }, [1, nil, 2, 3, 4])
        XCTAssertEqual(try diff("a\r\nb", "a\nb").hunks, [])
        XCTAssertEqual(try diff("", "").rows.count, 0)
        XCTAssertNil(try diff("removed", "").rows.first?.right)
    }

    func testHighlightSeparateChangesAndUnicode() throws {
        let row = try XCTUnwrap(diff("甲👩🏽‍🔧 + 乙", "甲X + Y").rows.first)
        let left = try XCTUnwrap(row.left), right = try XCTUnwrap(row.right)
        XCTAssertEqual(left.emphasis.map { String(left.text[$0]) }, ["👩🏽‍🔧", "乙"])
        XCTAssertEqual(right.emphasis.map { String(right.text[$0]) }, ["X", "Y"])
    }

    func testLongSingleLineShowsAllContent() throws {
        let input = String(repeating: "甲", count: 159_990)
        let d = try diff(input + "秘密", input + "[NAME]")
        XCTAssertEqual(d.hunks, [d.rows.count - 1])
        XCTAssertEqual(d.rows.compactMap { $0.left?.text }.joined(), input + "秘密")
        XCTAssertEqual(d.rows.compactMap { $0.right?.text }.joined(), input + "[NAME]")
        XCTAssertEqual(d.rows.compactMap { $0.left?.number }, [1])
    }

    func testLargeFilesKeepAnchorsAndBlankLines() throws {
        let mid = (0..<2000).map { "line \($0)" }.joined(separator: "\n")
        let d = try diff("a\n\n" + mid + "\na", "b\nc\n\n" + mid + "\nb")
        XCTAssertEqual(d.hunks.count, 2)
        XCTAssertEqual(d.rows.filter { !$0.changed }.count, 2001)
    }
}
