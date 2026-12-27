import CoreGraphics
import XCTest
@testable import LinkCore

final class EdgeTests: XCTestCase {
    private let main = CGRect(x: 0, y: 0, width: 1000, height: 800)
    private var detector = EdgeDetector()

    private func sample(_ x: CGFloat, _ y: CGFloat, at time: TimeInterval,
                        enabled: Bool = true, screens: [CGRect]? = nil) -> EdgeHit? {
        detector.update(point: CGPoint(x: x, y: y), screens: screens ?? [main],
                        now: time, enabled: enabled)
    }

    func testPendingHoldIsStableThroughJitterAndReturnsFinalPointerHit() throws {
        let external = CGRect(x: -800, y: -100, width: 800, height: 500)
        let screens = [main, external]
        XCTAssertNil(detector.pendingHold)
        XCTAssertNil(sample(-800, 150, at: 2, screens: screens))
        let hold = try XCTUnwrap(detector.pendingHold)
        XCTAssertEqual(hold.hit, EdgeHit(screen: 1, edge: .left, fraction: 0.5))
        XCTAssertEqual(hold.frame, external)
        XCTAssertEqual(hold.start, 2)
        XCTAssertEqual(hold.deadline, detector.pendingDeadline)
        XCTAssertTrue(detector.isHolding)
        XCTAssertNil(sample(-798, 154, at: 2.1, screens: screens))
        XCTAssertEqual(detector.pendingHold, hold)
        XCTAssertEqual(sample(-799, 153, at: hold.deadline, screens: screens),
                       EdgeHit(screen: 1, edge: .left, fraction: 247.0 / 500))
        XCTAssertNil(detector.pendingHold)
        XCTAssertFalse(detector.isHolding)
    }

    func testProgressIsClampedAndUsesCustomDwell() throws {
        detector = EdgeDetector(dwell: 0.35)
        XCTAssertNil(sample(250, 800, at: 8))
        let hold = try XCTUnwrap(detector.pendingHold)
        XCTAssertEqual(hold.progress(at: 7.0), 0)
        XCTAssertEqual(hold.progress(at: hold.start), 0)
        XCTAssertEqual(hold.progress(at: 8.175), 0.5, accuracy: 1e-10)
        XCTAssertEqual(hold.progress(at: hold.deadline), 1)
        XCTAssertEqual(hold.progress(at: 9.0), 1)
        XCTAssertEqual(detector.pendingHold, hold)
    }

    func testDefaultDwellAndDeadlineAtTwoTenths() {
        XCTAssertNil(detector.pendingDeadline)
        XCTAssertNil(detector.pendingHold)
        XCTAssertNil(sample(999, 300, at: 0))
        XCTAssertEqual(detector.pendingDeadline, 0.2)
        XCTAssertNil(sample(998, 302, at: 0.199))
        XCTAssertEqual(detector.pendingDeadline, 0.2)
        XCTAssertEqual(sample(999, 300, at: 0.2)?.edge, .right)
        XCTAssertNil(detector.pendingDeadline)
        XCTAssertNil(detector.pendingHold)
        XCTAssertNil(sample(999, 300, at: 1))
        XCTAssertNil(detector.pendingDeadline)
        XCTAssertNil(detector.pendingHold)
    }

    func testCustomDwellUsesFirstSampleAsDeadlineOrigin() {
        detector = EdgeDetector(dwell: 0.35)
        XCTAssertNil(sample(250, 800, at: 8))
        XCTAssertEqual(detector.pendingDeadline, 8.35)
        XCTAssertNil(sample(250, 800, at: 8.349))
        XCTAssertEqual(detector.pendingDeadline, 8.35)
        XCTAssertEqual(sample(250, 800, at: 8.35)?.edge, .top)
        XCTAssertNil(detector.pendingDeadline)
        XCTAssertNil(detector.pendingHold)
    }

    func testHalfSecondDwellFiresOnlyOnceUntilExit() {
        detector = EdgeDetector(dwell: 0.5)
        XCTAssertNil(sample(999, 300, at: 0))
        XCTAssertNil(sample(998, 302, at: 0.499))
        XCTAssertEqual(sample(1000, 300, at: 0.5), .init(screen: 0, edge: .right, fraction: 0.625))
        XCTAssertNil(sample(999, 300, at: 10))
        XCTAssertNil(sample(999, 500, at: 11))
        XCTAssertNil(sample(999, 500, at: 12))
        XCTAssertNil(sample(940, 500, at: 13))
        XCTAssertNil(sample(999, 500, at: 14))
        XCTAssertEqual(sample(999, 500, at: 14.5)?.edge, .right)
    }

    func testAllDirectionsAndAppKitCoordinates() {
        let cases: [(CGFloat, CGFloat, Edge)] = [
            (0, 600, .left), (999, 600, .right), (250, 800, .top), (250, 0, .bottom)
        ]
        for (x, y, edge) in cases {
            detector = EdgeDetector()
            XCTAssertNil(sample(x, y, at: 0))
            let expected = EdgeHit(screen: 0, edge: edge, fraction: 0.25)
            XCTAssertEqual(detector.pendingHold?.hit, expected)
            XCTAssertEqual(detector.pendingHold?.frame, main)
            XCTAssertEqual(sample(x, y, at: 0.5), expected)
            XCTAssertNil(detector.pendingHold)
        }
    }

    func testSlidingAlongEdgeReschedulesDeadline() {
        XCTAssertNil(sample(1, 220, at: 0))
        XCTAssertEqual(detector.pendingDeadline, 0.2)
        XCTAssertNil(sample(1, 250, at: 0.125))
        XCTAssertEqual(detector.pendingHold?.start, 0.125)
        XCTAssertEqual(detector.pendingHold?.hit.fraction, 550.0 / 800)
        XCTAssertEqual(detector.pendingHold?.progress(at: 0.125), 0)
        XCTAssertEqual(detector.pendingDeadline, 0.325)
        XCTAssertNil(sample(1, 250, at: 0.2))
        XCTAssertEqual(sample(1, 250, at: 0.325)?.edge, .left)
        XCTAssertNil(detector.pendingDeadline)
        XCTAssertNil(detector.pendingHold)
    }

    func testBriefExitCancelsOldDeadline() {
        XCTAssertNil(sample(1, 250, at: 0))
        XCTAssertNil(sample(10, 250, at: 0.1))
        XCTAssertNil(detector.pendingDeadline)
        XCTAssertNil(detector.pendingHold)
        XCTAssertNil(sample(1, 250, at: 0.125))
        XCTAssertEqual(detector.pendingDeadline, 0.325)
        XCTAssertNil(sample(1, 250, at: 0.2))
        XCTAssertEqual(sample(1, 250, at: 0.325)?.edge, .left)
    }

    func testDragEndDoesNotWake() {
        XCTAssertNil(sample(999, 400, at: 0, enabled: false))
        XCTAssertNil(detector.pendingDeadline)
        XCTAssertNil(detector.pendingHold)
        XCTAssertNil(sample(999, 400, at: 0.1))
        XCTAssertNil(sample(999, 400, at: 0.5))
        XCTAssertNil(detector.pendingDeadline)
        XCTAssertNil(detector.pendingHold)
    }

    func testDisablingPendingDwellRequiresExitBeforeRearming() {
        XCTAssertNil(sample(999, 400, at: 0))
        XCTAssertEqual(detector.pendingDeadline, 0.2)
        XCTAssertNil(sample(999, 400, at: 0.2, enabled: false))
        XCTAssertNil(detector.pendingDeadline)
        XCTAssertNil(detector.pendingHold)
        XCTAssertNil(sample(999, 400, at: 1))
        XCTAssertNil(sample(999, 400, at: 2))
        XCTAssertNil(detector.pendingDeadline)
        XCTAssertNil(detector.pendingHold)
        XCTAssertNil(sample(500, 400, at: 3))
        XCTAssertNil(sample(999, 400, at: 4))
        XCTAssertEqual(detector.pendingDeadline, 4.2)
        XCTAssertEqual(sample(999, 400, at: 4.2)?.edge, .right)
    }

    func testSharedSeamWithNegativeCoordinates() {
        let screens = [main, CGRect(x: -800, y: -100, width: 800, height: 500)]
        for x: CGFloat in [-1, 0, 1] {
            XCTAssertNil(sample(x, 200, at: 0, screens: screens))
            XCTAssertNil(sample(x, 200, at: 1, screens: screens))
        }
        XCTAssertNil(sample(0, 600, at: 2, screens: screens))
        XCTAssertEqual(sample(0, 600, at: 2.5, screens: screens)?.edge, .left)
        XCTAssertNil(sample(-400, 100, at: 3, screens: screens))
        XCTAssertNil(sample(-800, 150, at: 4, screens: screens))
        XCTAssertEqual(sample(-800, 150, at: 4.5, screens: screens),
                       .init(screen: 1, edge: .left, fraction: 0.5))
    }

    func testVerticalSeamAndHotCornersIgnored() {
        let screens = [main, CGRect(x: 50, y: 800, width: 700, height: 500)]
        for point in [CGPoint(x: 400, y: 799), CGPoint(x: 400, y: 800), CGPoint(x: 400, y: 801),
                      CGPoint(x: 0, y: 1), CGPoint(x: 999, y: 800), CGPoint(x: 999, y: 0)] {
            XCTAssertNil(sample(point.x, point.y, at: 0, screens: screens))
            XCTAssertNil(sample(point.x, point.y, at: 1, screens: screens))
        }
        XCTAssertNil(sample(900, 800, at: 2, screens: screens))
        XCTAssertEqual(sample(900, 800, at: 2.5, screens: screens)?.edge, .top)
    }

    func testLayoutChangesAndClockResetInvalidateOldDwell() {
        XCTAssertNil(sample(0, 250, at: 10))
        XCTAssertNil(sample(0, 250, at: 10.3, screens: []))
        XCTAssertNil(detector.pendingHold)
        XCTAssertNil(sample(0, 250, at: 11))
        XCTAssertNil(sample(0, 250, at: 0))
        let resized = [CGRect(x: 0, y: 0, width: 1000, height: 700)]
        XCTAssertNil(sample(0, 250, at: 0.5, screens: resized))
        XCTAssertEqual(detector.pendingHold?.frame, resized.first)
        XCTAssertEqual(detector.pendingHold?.start, 0.5)
        XCTAssertEqual(sample(0, 250, at: 1, screens: resized)?.edge, .left)
    }
}
