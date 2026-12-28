import AppKit
import ApplicationServices
import LinkCore

/// Request the system's Lock Screen action once, then verify the same session.
@MainActor
enum LocalScreenLock {
    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    static func check() -> Result<UInt64, Refusal> {
        guard let session = ConsoleState.current(requireAwakeDisplay: false) else { return .failure(.unavailable) }
        if session.locked { return .failure(.alreadyLocked) }
        guard session.desktop else { return .failure(.unavailable) }
        guard hasAccessibility else { return .failure(.needsAccessibility) }
        return .success(session.auditID)
    }

    enum Refusal: Error {
        case alreadyLocked, needsAccessibility, unavailable
        var outcome: ScreenLockOutcome {
            switch self {
            case .alreadyLocked: return .alreadyLocked
            case .needsAccessibility: return .needsAccessibility
            case .unavailable: return .unavailable
            }
        }
    }

    /// An accepted or indeterminate AX press still needs a session check.
    static func submit(session: UInt64) -> ScreenLockOutcome? {
        let deadline = ContinuousClock.now + .seconds(1)
        guard let target = SystemLockMenu.find() else {
            events.notice("Screen lock system menu unavailable")
            return hasAccessibility ? .unavailable : .needsAccessibility
        }
        switch check() {
        case .failure(let refusal): return refusal.outcome
        case .success(let current) where current != session: return .expired
        case .success: break
        }
        guard ContinuousClock.now < deadline else { return .expired }
        let response = target.press()
        events.notice("Screen lock system menu press result=\(response.rawValue)")
        switch response {
        case .success, .cannotComplete: return nil
        case .apiDisabled: return .needsAccessibility
        default: return .unavailable
        }
    }

    static func observe(session: UInt64) async -> ScreenLockOutcome {
        let deadline = ContinuousClock.now + .seconds(3)
        while !Task.isCancelled, ContinuousClock.now < deadline {
            if let state = ConsoleState.current(requireAwakeDisplay: false) {
                guard state.auditID == session else { return .unconfirmed }
                if state.locked { return .locked }
            }
            try? await Task.sleep(for: .milliseconds(60))
        }
        return .unconfirmed
    }
}
