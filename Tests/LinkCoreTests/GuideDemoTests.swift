import XCTest
@testable import LinkCore

final class GuideDemoTests: XCTestCase {
    private func neighbor(_ name: String, manual: Edge? = nil) -> Neighbor {
        var device = Neighbor(name: name, publicKey: Data(name.utf8))
        device.peerID = name
        device.manualEdge = manual
        return device
    }

    private func link(_ peer: String, _ screen: String, _ edge: Edge, anchor: Double = 0.5) -> LinkPosition {
        LinkPosition(screenID: screen, peerID: peer, peerScreenID: peer + "-display", edge: edge, fraction: anchor)
    }

    func testEmptyListProvidesOneIllustrationWithoutInventingAPairing() {
        let options = GuideDemo.options(devices: [], layout: [link("other", "main", .left)], dwell: .standard)
        XCTAssertEqual(options.count, 1)
        XCTAssertNil(options.first?.deviceID)
        XCTAssertEqual(options.first?.name, "")
        XCTAssertNil(options.first?.screenID)
        XCTAssertNil(options.first?.edge)
        XCTAssertEqual(options.first?.displayEdge, .right)
        XCTAssertEqual(options.first?.secondsText, "0.2")
    }

    func testOptionsPreserveDeviceAndLayoutOrderAndDeduplicateOnlyWithinOneDevice() {
        let a = neighbor("a"), b = neighbor("b"), c = neighbor("c")
        let layout = [
            link("b", "external", .top), link("a", "external", .top),
            link("a", "built-in", .top), link("a", "external", .left),
            link("a", "external", .top, anchor: 0.8), link("unpaired", "external", .bottom)
        ]
        let options = GuideDemo.options(devices: [a, c, b], layout: layout, dwell: .standard)
        XCTAssertEqual(options.map(\.deviceID), [a.id, a.id, a.id, c.id, b.id])
        XCTAssertEqual(options.map(\.name), ["a", "a", "a", "c", "b"])
        XCTAssertEqual(options.map(\.edge), [.top, .top, .left, nil, .top])
        XCTAssertEqual(options.map(\.screenID), ["external", "built-in", "external", nil, "external"])
        XCTAssertTrue(options.allSatisfy { $0.dwell == .standard })
    }

    func testManualEdgeOverridesAllAutomaticPositions() throws {
        let layout = [link("mini", "main", .left), link("mini", "external", .bottom)]
        for edge in Edge.allCases {
            let device = neighbor("mini", manual: edge)
            let options = GuideDemo.options(devices: [device], layout: layout, dwell: .standard)
            XCTAssertEqual(options.count, 1)
            let demo = try XCTUnwrap(options.first)
            XCTAssertEqual(demo.deviceID, device.id)
            XCTAssertEqual(demo.edge, edge)
            XCTAssertEqual(demo.displayEdge, edge)
            XCTAssertNil(demo.screenID)
        }
    }

    func testAutomaticPairingReusesDisplayIdentityAndRejectsAmbiguousMatches() {
        var device = neighbor("mini")
        device.peerID = nil
        device.screenIDs = ["mini-display"]
        let match = link("mini", "external", .bottom)
        let conflict = LinkPosition(screenID: "main", peerID: "other", peerScreenID: "mini-display",
                                    edge: .right, fraction: 0.5)
        let known = GuideDemo.options(devices: [device], layout: [match], dwell: .standard)
        XCTAssertEqual(known.first?.edge, .bottom)
        let ambiguous = GuideDemo.options(devices: [device], layout: [match, conflict], dwell: .standard)
        XCTAssertEqual(ambiguous.count, 1)
        XCTAssertEqual(ambiguous.first?.deviceID, device.id)
        XCTAssertNil(ambiguous.first?.edge)
        XCTAssertNil(ambiguous.first?.screenID)
    }

    func testTimingAndPrecisionAtBothLimitsAndBetween() throws {
        for (input, text) in [("0.05", "0.05"), ("0.125", "0.125"), ("1.0", "1"),
                              ("1.010", "1.01"), ("4.999", "4.999"), ("5", "5")] {
            let dwell = try XCTUnwrap(DwellTime(input: input))
            let demo = try XCTUnwrap(GuideDemo.options(devices: [], layout: [], dwell: dwell).first)
            XCTAssertEqual(demo.secondsText, text)
            XCTAssertEqual(demo.arrival, 1.12)
            XCTAssertEqual(demo.trigger, 1.12 + dwell.seconds)
            XCTAssertEqual(demo.finish, demo.trigger + 1.25)
            XCTAssertEqual(demo.holdProgress(at: -1), 0)
            XCTAssertEqual(demo.holdProgress(at: demo.arrival), 0)
            for fraction in [0.25, 0.5, 0.75] {
                XCTAssertEqual(demo.holdProgress(at: demo.arrival + dwell.seconds * fraction),
                               fraction, accuracy: 1e-12)
            }
            XCTAssertEqual(demo.holdProgress(at: demo.trigger), 1)
            XCTAssertEqual(demo.holdProgress(at: demo.finish), 1)
        }
    }
}
