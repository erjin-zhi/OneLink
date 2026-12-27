import Foundation
import XCTest
import LinkCore

final class AppThemeTests: XCTestCase {
    func testFollowsSystemWhenMissingOrUnknown() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(AppTheme.load(from: defaults), .system)
        defaults.set("unknown-theme", forKey: "appTheme")
        XCTAssertEqual(AppTheme.load(from: defaults), .system)
    }

    func testSwitchingAndResetDoNotAffectOtherPreferences() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "showMenuBarIcon")
        for choice in [AppTheme.light, .dark, .system] {
            choice.save(to: defaults)
            let reloaded = try XCTUnwrap(UserDefaults(suiteName: suite))
            XCTAssertEqual(AppTheme.load(from: reloaded), choice)
            XCTAssertEqual(reloaded.object(forKey: "showMenuBarIcon") as? Bool, false)
        }
        XCTAssertNil(defaults.object(forKey: "appTheme"))
    }
}
