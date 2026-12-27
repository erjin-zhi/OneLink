import XCTest
import LinkCore

final class DisplayObservationTests: XCTestCase {
    private let off = RemotePanel(id: UUID().uuidString, asleep: true)
    private let on = RemotePanel(id: UUID().uuidString, asleep: false)

    func testMixedDisplaysAreAlreadyAwake() {
        XCTAssertEqual(Observation(reading: [off, on])?.state, .awake)
        XCTAssertEqual(Observation(reading: [off])?.state, .asleep)
    }

    func testWakeRequiresConfirmation() throws {
        XCTAssertEqual(Observation(reading: [off], afterWake: true)?.state, .stillOff)
        let awake = try XCTUnwrap(Observation(reading: [on, off], afterWake: true))
        XCTAssertEqual(awake.state, .woken)
        let data = try JSONEncoder().encode(awake)
        XCTAssertEqual(try JSONDecoder().decode(Observation.self, from: data), awake)
    }

    func testRejectsUnusableAndContradictorySnapshots() {
        XCTAssertNil(Observation(reading: []))
        XCTAssertNil(Observation(reading: [.init(id: "unknown", asleep: true)]))
        let invalid = #"{"state":"woken","panels":[{"id":"\#(off.id)","asleep":true}]}"#
        XCTAssertThrowsError(try JSONDecoder().decode(Observation.self, from: Data(invalid.utf8)))
    }
}
