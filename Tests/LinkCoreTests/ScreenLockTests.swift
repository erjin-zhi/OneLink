import Foundation
import LinkCore
import XCTest

final class ScreenLockTests: XCTestCase {
    private enum LegacyMessage: Codable, Equatable {
        case hello(name: String, pairing: Bool)
    }

    func testCompatibleHelloInBothDirections() throws {
        for pairing in [true, false] {
            let old = LegacyMessage.hello(name: "Mac mini", pairing: pairing)
            let data = try JSONEncoder().encode(old)
            XCTAssertEqual(try JSONDecoder().decode(LinkMessage.self, from: data),
                           .hello(name: "Mac mini", pairing: pairing, supportsLock: nil))
            let updated = LinkMessage.hello(name: "Mac mini", pairing: pairing, supportsLock: true)
            XCTAssertEqual(try JSONDecoder().decode(LegacyMessage.self, from: JSONEncoder().encode(updated)), old)
        }
    }

    func testLegacyRecordDefaultsOffAndOnlyLockConsentChanges() throws {
        var saved = Neighbor(name: "工作室", publicKey: Data(repeating: 2, count: 65))
        saved.manualEdge = .left
        saved.screenIDs = [UUID().uuidString]
        saved.peerID = UUID().uuidString
        saved.touchGrant = TouchGrant(key: Data(repeating: 3, count: 65), credentialID: UUID())
        saved.touchOnWake = true
        let second = Neighbor(name: saved.name, publicKey: Data(repeating: 6, count: 65))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let old = try encoder.encode([saved, second])
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("allowsLock"))
        var items = try JSONDecoder().decode([Neighbor].self, from: old)
        XCTAssertFalse(items[0].allowsLock)
        items[0].allowsLock = true
        var restored = try JSONDecoder().decode([Neighbor].self, from: encoder.encode(items))
        XCTAssertTrue(restored[0].allowsLock)
        XCTAssertFalse(restored[1].allowsLock)
        XCTAssertTrue(restored[0].isValid)
        XCTAssertEqual(restored[0].touchGrant, saved.touchGrant)
        restored[0].allowsLock = false
        XCTAssertEqual(try encoder.encode(restored), old)
        restored[1].allowsWake = false
        restored[1].allowsLock = true
        let lockOnly = try JSONDecoder().decode(Neighbor.self, from: encoder.encode(restored[1]))
        XCTAssertFalse(lockOnly.allowsWake)
        XCTAssertNil(lockOnly.touchGrant)
        XCTAssertTrue(lockOnly.allowsLock)
    }

    func testRequiresOptInAndMatchingSingleUseConfirmation() throws {
        var exchange = ScreenLockExchange()
        XCTAssertNil(exchange.begin())
        exchange.receivedPermission(false)
        XCTAssertNil(exchange.begin())
        exchange.receivedPermission(true)
        let id = try XCTUnwrap(exchange.begin())
        XCTAssertNil(exchange.begin())
        XCTAssertFalse(exchange.confirm(id: UUID()))
        XCTAssertFalse(exchange.finish(id: id, outcome: .locked))
        XCTAssertTrue(exchange.confirm(id: id))
        XCTAssertFalse(exchange.confirm(id: id))
        XCTAssertFalse(exchange.finish(id: UUID(), outcome: .locked))
        XCTAssertTrue(exchange.finish(id: id, outcome: .locked))
        XCTAssertFalse(exchange.finish(id: id, outcome: .locked))
        XCTAssertNil(exchange.pendingID)
    }

    func testAlreadyLockedOrDeniedNeedsNoShortcut() throws {
        var exchange = ScreenLockExchange()
        exchange.receivedPermission(true)
        for outcome: ScreenLockOutcome in [.alreadyLocked, .denied, .unavailable, .busy, .needsAccessibility] {
            let id = try XCTUnwrap(exchange.begin())
            XCTAssertTrue(exchange.finish(id: id, outcome: outcome))
            XCTAssertFalse(exchange.confirm(id: id))
        }
    }

    func testNoDelayedOrRevokedUserAction() throws {
        var exchange = ScreenLockExchange()
        let now = ContinuousClock.now
        exchange.receivedPermission(true)
        let id = try XCTUnwrap(exchange.begin(now: now))
        XCTAssertFalse(exchange.confirm(id: id, now: now + .seconds(3)))
        exchange.cancel()
        XCTAssertFalse(exchange.confirm(id: id, now: now))
        let next = try XCTUnwrap(exchange.begin(now: now))
        exchange.receivedPermission(false)
        exchange.receivedPermission(true)
        XCTAssertFalse(exchange.confirm(id: next, now: now))
        let last = try XCTUnwrap(exchange.begin(now: now))
        XCTAssertTrue(exchange.confirm(id: last, now: now))
        XCTAssertFalse(exchange.finish(id: last, outcome: .locked, now: now + .seconds(5)))
    }

    func testOneTicketPerConnectionAndNoReplay() throws {
        let id = UUID()
        var a = ScreenLockExchange(), b = ScreenLockExchange()
        XCTAssertNil(a.issue(id: id, allowed: false, session: 5))
        let token = try XCTUnwrap(a.issue(id: id, allowed: true, session: 5))
        a.revokeTicket(matching: UUID())
        XCTAssertNil(a.issue(id: UUID(), allowed: true, session: 5))
        XCTAssertFalse(b.consume(id: id, token: token, allowed: true, session: 5))
        XCTAssertFalse(a.consume(id: UUID(), token: token, allowed: true, session: 5))
        XCTAssertTrue(a.consume(id: id, token: token, allowed: true, session: 5))
        XCTAssertFalse(a.consume(id: id, token: token, allowed: true, session: 5))
    }

    func testRejectsChangedSessionRevocationTimeoutAndWrongNonce() throws {
        var receiver = ScreenLockExchange()
        let now = ContinuousClock.now
        for cause in ["session", "revoked", "regrant", "timeout", "token", "refused"] {
            let id = UUID()
            let token = try XCTUnwrap(receiver.issue(id: id, allowed: true, session: 5, now: now))
            if cause == "regrant" { receiver.revokeTicket() }
            if cause == "refused" { receiver.revokeTicket(matching: id) }
            XCTAssertFalse(receiver.consume(id: id, token: cause == "token" ? UUID() : token,
                                            allowed: cause != "revoked", session: cause == "session" ? 7 : 5,
                                            now: cause == "timeout" ? now + .seconds(3) : now), cause)
            XCTAssertFalse(receiver.consume(id: id, token: token, allowed: true, session: 5, now: now), cause)
        }
    }
}
