import XCTest
@testable import LinkCore

final class LayoutTests: XCTestCase {
    private let deviceA = "AAAAAAAA-0000-0000-0000-000000000001"
    private let deviceB = "BBBBBBBB-0000-0000-0000-000000000002"
    private let displayA = "AAAAAAAA-0000-0000-0000-000000000003"
    private let displayB = "BBBBBBBB-0000-0000-0000-000000000004"
    private let zeroID = "00000000-0000-0000-0000-000000000000"
    private let head = Data([1])
    private let previous = Data([2])

    private func link(_ side: Int) -> [Any] {
        [500, side, deviceA.lowercased(), displayA, deviceB, displayB, 35_437, 32_767]
    }

    private func data(_ current: [Any], version: Int = 3) throws -> Data {
        let stale: [Any] = [previous, 400, 0, 1, link(3)]
        let root: [String: Any] = ["head": head, "vers": version, "heap": [stale, current]]
        return try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
    }

    func testCurrentArrangementAndPeerWithoutScreenUUID() throws {
        var tablet = link(1)
        tablet[2] = "CCCCCCCC-0000-0000-0000-000000000005"
        tablet[3] = zeroID
        let snapshot = try data([head, 500, 1, previous, 2, tablet, link(1)])
        let positions = LinkLayout.decode(snapshot, localScreens: [zeroID, displayB.lowercased()])
        XCTAssertEqual(positions.map(\.peerScreenID), [zeroID, displayA])
        XCTAssertEqual(positions.last, LinkPosition(screenID: displayB, peerID: deviceA,
                                                    peerScreenID: displayA, edge: .right,
                                                    fraction: 32_767.0 / 65_535))
    }

    func testReciprocalDirectionsAndLocalAnchors() throws {
        let pairs: [(Edge, Edge)] = [(.top, .bottom), (.left, .right), (.bottom, .top), (.right, .left)]
        for (side, pair) in pairs.enumerated() {
            let snapshot = try data([head, 500, 2, previous, Data([3]), 1, link(side)])
            let a = try XCTUnwrap(LinkLayout.decode(snapshot, localScreens: [displayA]).first)
            let b = try XCTUnwrap(LinkLayout.decode(snapshot, localScreens: [displayB]).first)
            XCTAssertEqual(a.edge, pair.0)
            XCTAssertEqual(b.edge, pair.1)
            XCTAssertEqual(a.fraction, 35_437.0 / 65_535)
            XCTAssertEqual(b.fraction, 32_767.0 / 65_535)
            XCTAssertEqual(a.peerID, deviceB)
            XCTAssertEqual(b.peerID, deviceA)
        }
    }

    func testIgnoreUnrelatedOrAmbiguousDisplays() throws {
        let snapshot = try data([head, 500, 0, 1, link(1)])
        for local in [[], [zeroID], [deviceA], [displayB, displayA]] {
            XCTAssertTrue(LinkLayout.decode(snapshot, localScreens: local).isEmpty)
        }
    }

    func testMalformedOrFutureSnapshotsDoNotWakeOldPeers() throws {
        let invalid: [[Any]] = [
            [], [head, 500, Int.max, 0], [head, 500, -1, 1],
            [head, 500, 0, -1], [head, 500, 0, 0], [head, 500, 0, 2, link(1)],
            [head, 500, 0, 1, link(4)], [head, 500, 0, 1, ["incomplete"]]
        ]
        for node in invalid {
            XCTAssertTrue(LinkLayout.decode(try data(node), localScreens: [displayB]).isEmpty)
        }
        let future = try data([head, 500, 0, 1, link(1)], version: 4)
        XCTAssertTrue(LinkLayout.decode(future, localScreens: [displayB]).isEmpty)
        XCTAssertTrue(LinkLayout.decode(Data([1]), localScreens: [displayB]).isEmpty)
    }
}
