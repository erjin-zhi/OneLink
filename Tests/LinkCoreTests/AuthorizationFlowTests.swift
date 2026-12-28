import Foundation
import XCTest
@testable import LinkCore

final class AuthorizationFlowTests: XCTestCase {
    private let now = ContinuousClock.now
    private let peer = UUID(), lock = UUID()
    private let key = Data(repeating: 4, count: 65), replacement = Data(repeating: 5, count: 65)
    private let binding = Data(repeating: 1, count: 32), reconnect = Data(repeating: 2, count: 32)

    private var application: AccessApplication {
        AccessApplication(peer: peer, key: key, binding: binding, now: now)
    }

    func testManualWakeStartsConfirmationWithoutEdgeOptInOnlyAfterAnAuthorizedLitScreen() throws {
        for state in [RemoteState.awake, .woken] {
            let request = try XCTUnwrap(WakeIntent.manual.confirmation(after: state, peer: peer, binding: binding,
                                                                       authorized: true, edgeEnabled: false))
            XCTAssertEqual(request.phase, .requested)
            XCTAssertEqual(request.peer, peer)
            XCTAssertEqual(request.binding, binding)
            XCTAssertFalse(request.accepts(.unlocked, peer: peer, request: request.id, binding: binding, authorized: true))
            XCTAssertNil(WakeIntent.manual.confirmation(after: state, peer: peer, binding: binding,
                                                        authorized: false, edgeEnabled: true))
            for missing in [nil, Data(), Data(repeating: 0, count: 31)] {
                XCTAssertNil(WakeIntent.manual.confirmation(after: state, peer: peer, binding: missing,
                                                            authorized: true, edgeEnabled: true))
            }
        }
    }

    func testCheckAndDisplayOnlyNeverPromptAndEdgeStillRequiresOptIn() {
        XCTAssertFalse(WakeIntent.check.wakesScreen)
        for intent in [WakeIntent.displayOnly, .manual, .automatic] { XCTAssertTrue(intent.wakesScreen) }
        for state in [RemoteState.awake, .woken, .asleep, .stillOff] {
            for intent in [WakeIntent.check, .displayOnly] {
                XCTAssertNil(intent.confirmation(after: state, peer: peer, binding: binding, authorized: true, edgeEnabled: true))
            }
            XCTAssertNil(WakeIntent.automatic.confirmation(after: state, peer: peer, binding: binding,
                                                           authorized: true, edgeEnabled: false))
            XCTAssertNil(WakeIntent.automatic.confirmation(after: state, peer: peer, binding: binding,
                                                           authorized: false, edgeEnabled: true))
            for intent in [WakeIntent.automatic, .manual] {
                let request = intent.confirmation(after: state, peer: peer, binding: binding, authorized: true, edgeEnabled: true)
                XCTAssertEqual(request != nil, state == .awake || state == .woken)
            }
        }
    }

    func testUnlockNotificationCanWaitForDesktopButNeverAcrossSessionOrGrantChanges() {
        let watch = UnlockObservation(application: application, lock: lock, session: 42, now: now)
        func check(_ session: UInt64?, _ desktop: Bool, canRetry: Bool = true) -> TouchOutcome? {
            watch.outcome(lock: lock, session: session, key: key, binding: binding, desktopConfirmed: desktop,
                          canRetry: canRetry, now: now)
        }
        XCTAssertNil(check(nil, false))
        XCTAssertNil(check(42, false))
        XCTAssertEqual(check(42, true), .unlocked)
        XCTAssertEqual(check(43, false), .stale)
        XCTAssertEqual(check(nil, false, canRetry: false), .stale)
        XCTAssertEqual(check(42, false, canRetry: false), .stale)
        for (period, grant, channel) in [(UUID(), key, binding), (lock, replacement, binding), (lock, key, reconnect)] {
            XCTAssertEqual(watch.outcome(lock: period, session: nil, key: grant, binding: channel,
                                         desktopConfirmed: false, canRetry: true, now: now), .stale)
        }
        XCTAssertEqual(watch.outcome(lock: lock, session: nil, key: key, binding: binding,
                                     desktopConfirmed: false, canRetry: true, now: now + .seconds(15)), .unlockFailed)
    }

    func testConsentIsBoundToOneLiveApplication() {
        let a = application
        XCTAssertTrue(a.matches(peer: peer, request: a.id, key: key, binding: binding, now: now + .milliseconds(119_999)))
        XCTAssertFalse(a.matches(peer: peer, request: a.id, key: key, binding: binding, now: now + .seconds(120)))
        XCTAssertFalse(a.matches(peer: UUID(), request: a.id, key: key, binding: binding, now: now))
        XCTAssertFalse(a.matches(peer: peer, request: application.id, key: key, binding: binding, now: now))
        for (k, b) in [(Data(), binding), (key, Data())] {
            let invalid = AccessApplication(peer: peer, key: k, binding: b, now: now)
            XCTAssertFalse(invalid.matches(peer: peer, request: invalid.id, key: k, binding: b, now: now))
        }
    }

    func testPrematureRepeatedAndForeignReceiptsCannotAdvanceOrExtendWait() {
        var request = UnlockRequest(peer: peer, binding: binding, now: now)
        XCTAssertFalse(request.advance(to: .waiting, now: now))
        XCTAssertFalse(request.advance(to: .signed, now: now))
        XCTAssertEqual(request.phase, .requested)
        XCTAssertTrue(request.advance(to: .signing, now: now))
        XCTAssertFalse(request.advance(to: .waiting, now: now))
        XCTAssertTrue(request.advance(to: .signed, now: now))
        XCTAssertFalse(request.advance(to: .signing, now: now))
        XCTAssertEqual(request.phase, .signed)
        let accepted = now + .seconds(19)
        XCTAssertTrue(request.advance(to: .waiting, now: accepted))
        XCTAssertFalse(request.advance(to: .waiting, now: accepted + .seconds(10)))
        XCTAssertFalse(request.matches(peer: UUID(), request: request.id, binding: binding, now: accepted))
        XCTAssertFalse(request.matches(peer: peer, request: UUID(), binding: binding, now: accepted))
        XCTAssertFalse(request.matches(peer: peer, request: request.id, binding: reconnect, now: accepted))
        XCTAssertTrue(request.matches(peer: peer, request: request.id, binding: binding, now: accepted + .milliseconds(19_999)))
        XCTAssertFalse(request.matches(peer: peer, request: request.id, binding: binding, now: accepted + .seconds(20)))
    }

    func testReceiptRequiresLiveAuthorizationAndPriorWaitingPhase() {
        var request = UnlockRequest(peer: peer, binding: binding, now: now)
        func accepts(_ result: TouchOutcome, authorized: Bool = true) -> Bool {
            request.accepts(result, peer: peer, request: request.id, binding: binding, authorized: authorized, now: now)
        }
        XCTAssertFalse(accepts(.unlocked))
        XCTAssertFalse(accepts(.awaitingUnlock))
        XCTAssertTrue(accepts(.denied, authorized: false))
        XCTAssertTrue(request.advance(to: .signing, now: now))
        XCTAssertFalse(accepts(.unlocked))
        XCTAssertTrue(request.advance(to: .signed, now: now))
        XCTAssertFalse(accepts(.unlocked))
        XCTAssertFalse(accepts(.awaitingUnlock, authorized: false))
        XCTAssertTrue(accepts(.awaitingUnlock))
        XCTAssertTrue(request.advance(to: .waiting, now: now))
        XCTAssertFalse(accepts(.awaitingUnlock))
        XCTAssertFalse(accepts(.unlocked, authorized: false))
        XCTAssertTrue(accepts(.unlocked))
        XCTAssertFalse(request.accepts(.unlocked, peer: peer, request: request.id, binding: reconnect,
                                       authorized: true, now: now))
        XCTAssertFalse(request.accepts(.unlocked, peer: peer, request: request.id, binding: binding,
                                       authorized: true, now: now + .seconds(20)))
    }

    func testLateWaitingReceiptCannotReviveExpiredRequest() {
        var request = UnlockRequest(peer: peer, binding: binding, now: now)
        XCTAssertTrue(request.advance(to: .signing, now: now))
        XCTAssertTrue(request.advance(to: .signed, now: now + .milliseconds(19_999)))
        let deadline = now + .seconds(20)
        XCTAssertFalse(request.matches(peer: peer, request: request.id, binding: binding, now: deadline))
        XCTAssertFalse(request.advance(to: .waiting, now: deadline))
        XCTAssertEqual(request.phase, .signed)
        XCTAssertEqual(request.expires, deadline)
    }

    func testOnlySameLockAndConfirmedDesktopCanReportUnlockWithinWaitWindow() {
        let watch = UnlockObservation(application: application, lock: lock, session: 42, now: now)
        XCTAssertEqual(watch.outcome(lock: lock, session: 42, key: key, binding: binding,
                                     desktopConfirmed: true, now: now + .milliseconds(14_999)), .unlocked)
        XCTAssertEqual(watch.outcome(lock: lock, session: 42, key: key, binding: binding,
                                     desktopConfirmed: true, now: now + .seconds(15)), .unlockFailed)
        let invalid: [(UUID, UInt64?, Data?, Data?, Bool)] = [
            (lock, 42, key, binding, false), (UUID(), 42, key, binding, true),
            (lock, 43, key, binding, true), (lock, nil, key, binding, true),
            (lock, 42, nil, binding, true), (lock, 42, replacement, binding, true),
            (lock, 42, key, nil, true), (lock, 42, key, reconnect, true)
        ]
        for (currentLock, session, approved, channel, confirmed) in invalid {
            XCTAssertEqual(watch.outcome(lock: currentLock, session: session, key: approved, binding: channel,
                                         desktopConfirmed: confirmed, now: now), .stale)
        }
    }

    func testObservationCannotOutliveItsApplication() {
        let watch = UnlockObservation(application: application, lock: lock, session: 42, now: now + .seconds(110))
        XCTAssertEqual(watch.outcome(lock: lock, session: 42, key: key, binding: binding,
                                     desktopConfirmed: true, now: now + .seconds(120)), .stale)
    }
}
