import SwiftUI
import XCTest
@testable import Laundry

final class PanelLayoutTests: XCTestCase {
    @MainActor func testDetailsKeepCompactWidthAndFitShortDisplays() {
        let session = Session()
        session.phase = .review
        session.inputNames = ["test.pdf"]
        session.counts = Dictionary(uniqueKeysWithValues: categoryOrder.map { ($0, 1) })
        session.selected = Set(categoryOrder)
        session.activity = [ActivityEntry(elapsed: 1, event: EngineEvent(type: "review"))]
        session.detail = true
        session.availablePanelHeight = 1100
        func size() -> CGSize {
            NSHostingView(rootView: PanelView(s: session)).fittingSize
        }
        let compact = size()
        session.expanded = true
        let expanded = size()
        XCTAssertEqual(expanded.width, compact.width)
        XCTAssertEqual(expanded.width, PanelView.width)
        XCTAssertGreaterThan(expanded.height, compact.height + 200)

        session.availablePanelHeight = 520
        let limited = size()
        XCTAssertEqual(limited.width, compact.width)
        XCTAssertLessThanOrEqual(limited.height, session.availablePanelHeight)
        XCTAssertGreaterThan(limited.height, 400)
        session.expanded = false
        session.availablePanelHeight = 1100
        XCTAssertEqual(size(), compact)
    }
}
