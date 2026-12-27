import XCTest
import LinkCore

final class WakePoseTests: XCTestCase {
    func testWinkHasAClosedEntranceOpenHoldAndClosedExit() {
        for t in [-1, 0, WakePose.duration, 10] {
            let pose = WakePose(elapsed: t)
            XCTAssertEqual(pose.eye, 0)
            XCTAssertEqual(pose.opacity, 0)
        }
        XCTAssertEqual(WakePose(elapsed: 0.14).opacity, 1)
        XCTAssertEqual(WakePose(elapsed: 0.14).eye, 0)
        XCTAssertEqual(WakePose(elapsed: 0.25).eye, 0.5, accuracy: 0.001)
        XCTAssertEqual(WakePose(elapsed: 0.5).eye, 1)
        XCTAssertEqual(WakePose(elapsed: 1.2).eye, 1)
        XCTAssertEqual(WakePose(elapsed: WakePose.duration - 0.1).eye, 0)
    }

    func testReducedMotionHasOnlyOneStillPose() {
        for t in [0.0, 0.14, 0.63, WakePose.duration - 0.01] {
            let pose = WakePose(elapsed: t, reduced: true)
            XCTAssertEqual(pose.eye, 1)
            XCTAssertEqual(pose.opacity, 1)
        }
        XCTAssertEqual(WakePose(elapsed: WakePose.duration, reduced: true).opacity, 0)
    }

    func testAllEdgesClampIntoVisibleDisplay() {
        let screen = CGRect(x: -240, y: 982, width: 1920, height: 1080)
        let visible = CGRect(x: -163, y: 982, width: 1843, height: 1056)
        for edge in Edge.allCases {
            for fraction in [0, 0.01, 0.5, 0.99, 1] {
                let hit = EdgeHit(screen: 1, edge: edge, fraction: fraction)
                let frame = WakePose.frame(at: hit, screen: screen, visible: visible)
                XCTAssertTrue(visible.contains(frame))
                XCTAssertEqual(frame.width, 68)
                XCTAssertEqual(frame.height, 68)
                switch edge {
                case .left: XCTAssertEqual(frame.minX, visible.minX)
                case .right: XCTAssertEqual(frame.maxX, screen.maxX - 12)
                case .top: XCTAssertEqual(frame.maxY, visible.maxY)
                case .bottom: XCTAssertEqual(frame.minY, screen.minY + 12)
                }
            }
        }
    }
}
