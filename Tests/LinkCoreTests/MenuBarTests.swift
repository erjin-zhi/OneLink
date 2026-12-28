import Foundation
import XCTest
import LinkCore

final class MenuBarTests: XCTestCase {
    func testAppLinksOpenCatalogAndOneLinkDetails() {
        XCTAssertEqual(AppPage.catalog.url.absoluteString, "https://erjin-zhi.github.io/apps/")
        XCTAssertEqual(AppPage.oneLink.url.absoluteString, "https://erjin-zhi.github.io/apps/#onelink")
        for page in AppPage.allCases {
            XCTAssertNil(page.url.query)
            XCTAssertNil(page.url.user)
            XCTAssertNil(page.url.password)
        }
    }

    func testOwlByDefaultAndClassicPersistsWithoutShowingHiddenItem() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(MenuIconStyle.load(from: defaults), .owl)
        defaults.set("future-style", forKey: "menuBarIconStyle")
        XCTAssertEqual(MenuIconStyle.load(from: defaults), .owl)
        defaults.set(false, forKey: "showMenuBarIcon")
        for style in [MenuIconStyle.classic, .owl] {
            style.save(to: defaults)
            let next = try XCTUnwrap(UserDefaults(suiteName: suite))
            XCTAssertEqual(MenuIconStyle.load(from: next), style)
            XCTAssertEqual(next.object(forKey: "showMenuBarIcon") as? Bool, false)
        }
    }

    func testSingleShortcutHasNoIntermediateChoice() throws {
        let device = Neighbor(name: "Mac mini", publicKey: Data(repeating: 1, count: 65))
        XCTAssertTrue(WakeShortcut.items(for: []).isEmpty)
        let items = WakeShortcut.items(for: [device])
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.title, "立即唤醒")
        XCTAssertEqual(items.first?.lockTitle, "立即锁定")
        XCTAssertEqual(items.first?.id, device.id)
        XCTAssertEqual(items.first?.name, device.name)
    }

    func testMultipleShortcutsHaveDistinctStableLabelsEvenWhenShortened() {
        let long = String(repeating: "工作", count: 9)
        let names = ["Mac", "Mac", long + "甲" + long, long + "乙" + long, "客厅"]
        let devices = names.enumerated().map {
            Neighbor(name: $1, publicKey: Data(repeating: UInt8($0), count: 65))
        }
        let items = WakeShortcut.items(for: devices)
        XCTAssertEqual(items.map(\.id), devices.map(\.id))
        XCTAssertEqual(Set(items.map(\.title)).count, names.count)
        XCTAssertEqual(Set(items.map(\.lockTitle)).count, names.count)
        XCTAssertEqual(Set(items.map(\.fullName)).count, names.count)
        XCTAssertTrue(zip(items, devices).allSatisfy { $0.fullName.hasPrefix($1.name) })
        XCTAssertTrue(items.allSatisfy { $0.title.hasPrefix("立即唤醒 · ") && $0.name.count <= 31 })
        XCTAssertEqual(items.last?.title, "立即唤醒 · 客厅")
        XCTAssertEqual(items.last?.lockTitle, "立即锁定 · 客厅")
        XCTAssertEqual(WakeShortcut.items(for: devices.reversed()), items.reversed())
    }

    func testWidthFittingCannotMergeTwoShortcutNames() {
        let devices = ["办公室一楼", "办公室二楼"].map {
            Neighbor(name: $0, publicKey: Data(repeating: UInt8($0 == "办公室一楼" ? 1 : 2), count: 65))
        }
        let labels = WakeShortcut.items(for: devices) { _ in "办公…楼" }
        XCTAssertEqual(Set(labels.map(\.title)).count, devices.count)
        XCTAssertTrue(zip(labels, devices).allSatisfy { $0.fullName.hasPrefix($1.name) })
    }
}
