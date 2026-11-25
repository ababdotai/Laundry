import XCTest
@testable import Laundry

final class DrumCycleTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 10_000)
    private func time(_ offset: Double) -> Date { start.addingTimeInterval(offset) }

    func testFillsSpinsAndPausesForReview() {
        var cycle = DrumCycle()
        cycle.transition(to: .scanning, at: start)
        XCTAssertEqual(cycle.frame(at: start).water, 0)
        let filling = cycle.frame(at: time(0.5))
        XCTAssertGreaterThan(filling.inlet, 0)
        XCTAssertGreaterThan(filling.water, 0)
        let spinning = cycle.frame(at: time(2))
        XCTAssertGreaterThan(spinning.water, filling.water)
        XCTAssertGreaterThan(spinning.angle, filling.angle)
        XCTAssertGreaterThan(spinning.foam, 0)
        cycle.transition(to: .review, at: time(2))
        XCTAssertEqual(cycle.frame(at: time(2)).water, spinning.water)
        XCTAssertEqual(cycle.frame(at: time(4)).angle, cycle.frame(at: time(40)).angle)
        XCTAssertEqual(cycle.frame(at: time(4)).foam, 0)
    }

    func testEvenAFastWashDrainsBeforeCheckmark() {
        var cycle = DrumCycle()
        cycle.transition(to: .scanning, at: start)
        cycle.transition(to: .review, at: time(2))
        cycle.transition(to: .washing, at: time(3))
        let water = cycle.frame(at: time(3.01)).water
        cycle.transition(to: .ready, at: time(3.01))
        XCTAssertEqual(cycle.frame(at: time(3.01)).water, water)
        let halfway = cycle.frame(at: time(3.6))
        XCTAssertGreaterThan(halfway.water, 0)
        XCTAssertLessThan(halfway.water, water)
        XCTAssertFalse(halfway.finished)
        let drained = cycle.frame(at: time(3.01 + DrumCycle.drainTime))
        XCTAssertEqual(drained.water, 0)
        XCTAssertTrue(drained.finished)
        cycle.transition(to: .idle, at: time(5))
        XCTAssertFalse(cycle.frame(at: time(5)).finished)
    }

    func testReducedMotionAndInterruptedJob() {
        var cycle = DrumCycle()
        cycle.transition(to: .scanning, at: start)
        let still = cycle.frame(at: time(1), reducedMotion: true)
        XCTAssertEqual(still.angle, 0)
        XCTAssertEqual(still.foam, 0)
        XCTAssertGreaterThan(still.water, 0)
        cycle.transition(to: .failed, at: time(2))
        XCTAssertEqual(cycle.frame(at: time(2)).water, 0)
        XCTAssertFalse(cycle.frame(at: time(2)).finished)
        cycle.transition(to: .scanning, at: time(3))
        XCTAssertEqual(cycle.frame(at: time(3)).angle, 0)
        cycle.transition(to: .ready, at: time(4))
        XCTAssertTrue(cycle.frame(at: time(4), reducedMotion: true).finished)
    }
}
