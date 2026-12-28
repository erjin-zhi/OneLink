import Foundation

/// Only an explicit wake or an opted-in edge gesture can start a request.
/// An unsolicited screen update is never an intent.
package enum WakeIntent {
    case manual, automatic, displayOnly, check

    package var wakesScreen: Bool { self != .check }

    package func confirmation(after state: RemoteState, peer: UUID, binding: Data?,
                              authorized: Bool, edgeEnabled: Bool) -> UnlockRequest? {
        guard state == .awake || state == .woken, authorized,
              let binding, binding.count == 32 else { return nil }
        switch self {
        case .manual: break
        case .automatic where edgeEnabled: break
        default: return nil
        }
        return UnlockRequest(peer: peer, binding: binding)
    }
}

/// Kept in memory only. Consent is bound to a live pair, its offered signing
/// key and a specific connection. A second request cannot inherit an answer.
package struct AccessApplication: Equatable {
    package let peer: UUID
    package let id: UUID
    package let key: Data
    package let binding: Data
    package let expires: ContinuousClock.Instant

    package init(peer: UUID, id: UUID = UUID(), key: Data, binding: Data,
                 now: ContinuousClock.Instant = .now) {
        self.peer = peer
        self.id = id
        self.key = key
        self.binding = binding
        expires = now + .seconds(120)
    }

    package func matches(peer: UUID, request: UUID, key: Data?, binding: Data?,
                         now: ContinuousClock.Instant = .now) -> Bool {
        now < expires && self.peer == peer && id == request && self.key == key &&
            self.binding == binding && self.binding.count == 32 && self.key.count == 65
    }
}

/// All timestamps are local monotonic instants. There is no success transition
/// directly from sending a signature to reporting that macOS unlocked.
package struct UnlockRequest {
    package enum Phase: Equatable { case requested, signing, signed, waiting }
    package let id = UUID()
    package let peer: UUID
    package let binding: Data
    package private(set) var phase: Phase = .requested
    package private(set) var expires: ContinuousClock.Instant

    package init(peer: UUID, binding: Data, now: ContinuousClock.Instant = .now) {
        self.peer = peer
        self.binding = binding
        expires = now + .seconds(20)
    }

    package func matches(peer: UUID, request: UUID, binding: Data, now: ContinuousClock.Instant = .now) -> Bool {
        self.id == request && self.peer == peer && binding.count == 32 && self.binding == binding && now < expires
    }

    package func accepts(_ result: TouchOutcome, peer: UUID, request: UUID, binding: Data, authorized: Bool,
                         now: ContinuousClock.Instant = .now) -> Bool {
        guard matches(peer: peer, request: request, binding: binding, now: now) else { return false }
        switch result {
        case .unlocked: return authorized && phase == .waiting
        case .awaitingUnlock: return authorized && phase == .signed
        default: return true
        }
    }

    package mutating func advance(to next: Phase, now: ContinuousClock.Instant = .now) -> Bool {
        guard now < expires else { return false }
        switch (phase, next) {
        case (.requested, .signing), (.signing, .signed): break
        case (.signed, .waiting): expires = now + .seconds(20)
        default: return false
        }
        phase = next
        return true
    }
}

/// Submitting a credential to loginwindow is not proof of an unlock. Corroborate
/// the unlock notification on the receiver using the same foreground login session.
package struct UnlockObservation {
    package static let waitWindow: Duration = .seconds(15)
    package let application: AccessApplication
    package let lock: UUID
    package let session: UInt64
    package let expires: ContinuousClock.Instant

    package init(application: AccessApplication, lock: UUID, session: UInt64,
                 now: ContinuousClock.Instant = .now) {
        self.application = application
        self.lock = lock
        self.session = session
        expires = now + Self.waitWindow
    }

    /// After an unlock notification, WindowServer may briefly have no snapshot
    /// or still show loginwindow. Only those transitions may return nil to retry.
    package func outcome(lock: UUID, session: UInt64?, key: Data?, binding: Data?,
                         desktopConfirmed: Bool, canRetry: Bool = false,
                         now: ContinuousClock.Instant = .now) -> TouchOutcome? {
        guard now < expires else { return .unlockFailed }
        guard application.matches(peer: application.peer, request: application.id, key: key,
                                  binding: binding, now: now),
              self.lock == lock, session == nil || self.session == session else { return .stale }
        guard session != nil, desktopConfirmed else { return canRetry ? nil : .stale }
        return .unlocked
    }
}
