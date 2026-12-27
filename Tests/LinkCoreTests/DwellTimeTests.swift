import XCTest
@testable import LinkCore

final class DwellTimeTests: XCTestCase {
    func testCustomValues() {
        for input in ["0.2", " 0,2 ", ".2", "0.200", "0，2"] {
            XCTAssertEqual(DwellTime(input: input), .standard)
        }
        XCTAssertEqual(DwellTime(input: "0.05")?.milliseconds, 50)
        XCTAssertEqual(DwellTime(input: "5")?.seconds, 5)
        XCTAssertEqual(DwellTime(input: "0.275")?.text, "0.275")
        XCTAssertTrue(DwellTime.presets.contains(.standard))
    }

    func testInvalidValues() {
        for input in ["", " ", "NaN", "-1", "0", "0.049", "0.0001", "5.001", "0.1s", "2e1", "1.2.3"] {
            XCTAssertNil(DwellTime(input: input), input)
        }
    }

    func testPersistenceAndFallback() throws {
        let name = "OneLink.UnitTests." + UUID().uuidString
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        XCTAssertEqual(DwellTime.load(from: store).milliseconds, 200)
        let selected = try XCTUnwrap(DwellTime(input: "0.35"))
        selected.save(to: store)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: name))
        XCTAssertEqual(DwellTime.load(from: reopened), selected)
        reopened.set(-10, forKey: "edgeDwellMilliseconds")
        XCTAssertEqual(DwellTime.load(from: reopened), .standard)
    }
}
