import AppKit
import IOKit.pwr_mgt
import LinkCore

struct Problem: LocalizedError {
    let reason: String
    init(_ reason: String) { self.reason = reason }
    var errorDescription: String? { reason }
}

@MainActor
enum LocalDisplay {
    private static var activity = IOPMAssertionID(kIOPMNullAssertionID)
    private static var waking = false

    static func observe(wake: Bool) async throws -> Observation {
        try Task.checkCancellation()
        let initial = try read()
        guard wake, initial.state == .asleep else { return initial }
        guard !waking else { throw Problem("屏幕正在唤醒，请稍后检查。") }
        waking = true
        defer { waking = false }

        // The person is at the adjacent screen. Let the normal display idle
        // timer expire, reusing the activity identifier as required by IOKit.
        let result = IOPMAssertionDeclareUserActivity("唤邻点亮屏幕" as CFString,
                                                      kIOPMUserActiveLocal, &activity)
        guard result == kIOReturnSuccess else { throw Problem("系统未能点亮屏幕。") }

        // A power assertion alone is not proof the display woke up.
        let deadline = ContinuousClock.now + .seconds(5)
        while true {
            try await Task.sleep(for: .milliseconds(125))
            let current = try read(afterWake: true)
            if current.state == .woken || ContinuousClock.now >= deadline { return current }
        }
    }

    private static func read(afterWake: Bool = false) throws -> Observation {
        // Locking is allowed. A background login session must never operate
        // on a different user's console, including during fast user switching.
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              (session[kCGSessionUserIDKey as String] as? NSNumber)?.uint32Value == getuid()
        else { throw Problem("请先切回配对时使用的 Mac 账户。") }

        var screens = Panel.current().compactMap { panel -> RemotePanel? in
            guard CGDisplayIsOnline(panel.display) != 0 else { return nil }
            return RemotePanel(id: panel.id, asleep: CGDisplayIsAsleep(panel.display) != 0)
        }
        if screens.isEmpty {
            let main = CGMainDisplayID()
            if main != 0, CGDisplayIsOnline(main) != 0,
               let uuid = CGDisplayCreateUUIDFromDisplayID(main)?.takeRetainedValue() {
                screens.append(RemotePanel(id: CFUUIDCreateString(nil, uuid) as String,
                                           asleep: CGDisplayIsAsleep(main) != 0))
            }
        }
        guard let reading = Observation(reading: screens, afterWake: afterWake) else {
            throw Problem("未检测到显示器，请检查屏幕连接。")
        }
        return reading
    }
}
