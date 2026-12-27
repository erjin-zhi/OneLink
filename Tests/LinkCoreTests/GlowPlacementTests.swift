import XCTest
@testable import LinkCore

final class GlowPlacementTests: XCTestCase {
    private let screen = CGRect(x: -1920, y: 982, width: 1920, height: 1080)

    func testArtworkOriginAndInwardAxisOnAllEdges() {
        for (edge, x, y, axisX, axisY) in [
            (Edge.left, -1920, 1792, 1, 0), (.right, 0, 1792, -1, 0),
            (.bottom, -1440, 982, 0, 1), (.top, -1440, 2062, 0, -1)
        ] {
            let p = GlowPlacement(hit: EdgeHit(screen: 1, edge: edge, fraction: 0.25), screen: screen)
            XCTAssertEqual(p.frame.minX + p.origin.x, CGFloat(x))
            XCTAssertEqual(p.frame.minY + p.origin.y, CGFloat(y))
            XCTAssertEqual(-sin(p.radians), CGFloat(axisX), accuracy: 0.0001)
            XCTAssertEqual(cos(p.radians), CGFloat(axisY), accuracy: 0.0001)
            XCTAssertTrue(screen.contains(p.frame))
        }
    }

    func testNearCornersClipInsteadOfMovingTheCenter() {
        for edge in Edge.allCases {
            for fraction in [0.0125, 0.9875] {
                let p = GlowPlacement(hit: EdgeHit(screen: 1, edge: edge, fraction: fraction), screen: screen)
                XCTAssertTrue(screen.contains(p.frame))
                if edge == .left || edge == .right {
                    XCTAssertEqual(p.frame.minY+p.origin.y, screen.maxY-screen.height*fraction)
                    XCTAssertLessThan(p.frame.height, 256)
                } else {
                    XCTAssertEqual(p.frame.minX+p.origin.x, screen.minX+screen.width*fraction)
                    XCTAssertLessThan(p.frame.width, 256)
                }
            }
        }
    }
}
