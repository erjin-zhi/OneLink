import XCTest
@testable import LinkCore

final class RouteTests: XCTestCase {
    private let screens = ["internal", "external"]

    private func device(_ name: String, edge: Edge? = nil) -> Neighbor {
        var result = Neighbor(name: name, publicKey: Data(name.utf8))
        result.screenIDs = ["\(name)-display"]
        result.manualEdge = edge
        return result
    }

    private func position(_ name: String, at fraction: Double = 0.5,
                          display: String? = nil, edge: Edge = .right) -> LinkPosition {
        LinkPosition(screenID: screens[1], peerID: name, peerScreenID: display ?? "\(name)-display",
                     edge: edge, fraction: fraction)
    }

    private func route(_ neighbors: [Neighbor], _ layout: [LinkPosition], screen: Int = 1,
                       edge: Edge = .right, at fraction: Double = 0.5) -> Route {
        Route.resolve(EdgeHit(screen: screen, edge: edge, fraction: fraction),
                      screens: screens, layout: layout, neighbors: neighbors)
    }

    private func expect(_ route: Route, _ target: Neighbor? = nil,
                        file: StaticString = #filePath, line: UInt = #line) {
        switch (route, target) {
        case (.none, nil): break
        case let (.target(actual), .some(expected)):
            XCTAssertEqual(actual.id, expected.id, file: file, line: line)
        default:
            XCTFail("Unexpected route \(route), expected \(String(describing: target))", file: file, line: line)
        }
    }

    func testOnlyTheCorrectScreenEdgeAndConfiguredPeerMayTrigger() {
        let mini = device("mini")
        let layout = [position("mini")]
        expect(route([mini], layout), mini)
        for index in [-1, 0, 2] {
            expect(route([mini], layout, screen: index))
        }
        expect(route([mini], layout, edge: .left))
        expect(route([mini], [position("unknown")]))
        expect(route([], layout))
        expect(route([mini], []))
    }

    func testNearestAutomaticAnchorWinsRegardlessOfDiscoveryOrder() {
        let a = device("a"), b = device("b")
        let layout = [position("a", at: 0.2), position("b", at: 0.8)]
        for devices in [[a, b], [b, a]] {
            expect(route(devices, layout, at: 0.1), a)
            expect(route(devices, layout, at: 0.9), b)
        }
    }

    func testAmbiguousTargetsAreNeverSelectedByListOrder() {
        let a = device("a"), b = device("b")
        let layout = [position("a", at: 0.2), position("b", at: 0.8)]
        let manual = device("manual", edge: .right)
        for choice in [route([a, b], layout), route([b, a], layout, at: 0.503),
                       route([manual, b], layout, at: 0.2),
                       route([manual, device("second", edge: .right)], [])] {
            guard case .ambiguous = choice else { return XCTFail("Expected ambiguity, got \(choice)") }
        }
    }

    func testManualOverrideReplacesAutomaticEdgeAndWorksWithoutLayout() {
        let manual = device("mini", edge: .bottom)
        expect(route([manual], [position("mini")]))
        expect(route([manual], [], screen: 0, edge: .bottom), manual)
        expect(route([manual], [position("mini")], edge: .bottom), manual)
    }

    func testLearnedDeviceFollowsReplacementScreenAndRejectsReusedDisplay() {
        var mini = device("mini")
        mini.learn(in: [position("mini")])
        XCTAssertEqual(mini.peerID, "mini")
        let replaced = position("mini", display: "new-display", edge: .top)
        let reused = position("other", display: "mini-display")
        expect(route([mini], [replaced, reused], edge: .top), mini)
        expect(route([mini], [replaced, reused]))
        mini.learn(in: [reused])
        XCTAssertEqual(mini.peerID, "mini")
    }

    func testConflictingPairingEvidenceDoesNotChooseAnIdentity() {
        var mini = device("mini")
        mini.learn(in: [position("mini"), position("other", display: "mini-display")])
        XCTAssertNil(mini.peerID)
        expect(route([mini], [position("mini"), position("other", display: "mini-display", edge: .top)]))
    }

    func testAnonymousDisplayCannotBindAnUnknownPeer() {
        var mini = device("mini")
        let unknown = "00000000-0000-0000-0000-000000000000"
        mini.screenIDs = [unknown]
        let layout = [position("tablet", display: unknown)]
        mini.learn(in: layout)
        XCTAssertNil(mini.peerID)
        expect(route([mini], layout))
    }
}
