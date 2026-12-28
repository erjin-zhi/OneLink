import Foundation

/// Only the fixed system lock action can be requested. The receiver always
/// checks its own per-peer permission, regardless of the advertised state.
public enum ScreenLockMessage: Codable, Equatable, Sendable {
    case permission(allowed: Bool)
    case request(id: UUID)
    case challenge(id: UUID, token: UUID)
    case confirm(id: UUID, token: UUID)
    case result(id: UUID, outcome: ScreenLockOutcome)
}

public enum ScreenLockOutcome: String, Codable, Equatable, Sendable {
    case locked, alreadyLocked, denied, needsAccessibility, busy, unavailable, expired, unconfirmed
}

/// One instance per authenticated stream. Both clocks are monotonic and local:
/// a request delayed in transit cannot lock a computer minutes after a click.
package struct ScreenLockExchange {
    private struct Intent {
        let id: UUID
        var deadline: ContinuousClock.Instant
        var confirmed = false
    }
    private struct Ticket {
        let id: UUID
        let token: UUID
        let session: UInt64
        let deadline: ContinuousClock.Instant
    }
    private var intent: Intent?
    private var ticket: Ticket?
    package private(set) var peerAllowsLock: Bool?
    package var pendingID: UUID? { intent?.id }
    package init() {}

    package mutating func receivedPermission(_ enabled: Bool) {
        peerAllowsLock = enabled
        if !enabled { intent = nil }
    }

    package mutating func begin(now: ContinuousClock.Instant = .now) -> UUID? {
        guard peerAllowsLock == true, intent == nil else { return nil }
        let id = UUID()
        intent = Intent(id: id, deadline: now + .seconds(3))
        return id
    }

    package mutating func confirm(id: UUID, now: ContinuousClock.Instant = .now) -> Bool {
        guard let active = intent, active.id == id, !active.confirmed, now < active.deadline,
              peerAllowsLock == true else { return false }
        intent?.confirmed = true
        intent?.deadline = now + .seconds(5)
        return true
    }

    package mutating func finish(id: UUID, outcome: ScreenLockOutcome,
                                 now: ContinuousClock.Instant = .now) -> Bool {
        guard let active = intent, active.id == id, now < active.deadline,
              outcome != .locked || active.confirmed else { return false }
        intent = nil
        return true
    }

    package mutating func cancel() { intent = nil }
    package mutating func revokeTicket(matching id: UUID? = nil) {
        if id == nil || ticket?.id == id { ticket = nil }
    }

    package mutating func issue(id: UUID, allowed: Bool, session: UInt64,
                                now: ContinuousClock.Instant = .now) -> UUID? {
        guard allowed, ticket.map({ $0.deadline <= now }) ?? true else { return nil }
        let token = UUID()
        ticket = Ticket(id: id, token: token, session: session, deadline: now + .seconds(3))
        return token
    }

    package mutating func consume(id: UUID, token: UUID, allowed: Bool, session: UInt64,
                                  now: ContinuousClock.Instant = .now) -> Bool {
        guard let active = ticket, active.id == id else { return false }
        ticket = nil
        return allowed && active.token == token && active.session == session && now < active.deadline
    }
}
