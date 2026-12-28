import AppKit
import ApplicationServices
import Carbon.HIToolbox
import LinkCore

/// Targeted, one-shot credential submission to the current user's locked
/// loginwindow session. Fills the password directly via AXValue (never typing
/// password characters as keystrokes), re-verifies focus ownership on
/// loginwindow's secure field, and posts one Return key to trigger submission.
@MainActor
enum LockScreenUnlocker {
    enum SubmissionResult: Equatable {
        case submitted
        case noAccessibility
        case targetNotReady
        case credentialUnavailable
        case submitFailed
        case stale
    }

    static var hasAccessibility: Bool {
        AXIsProcessTrusted() && CGPreflightPostEventAccess()
    }

    static func openAccessibilitySettings() {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func submit(auditID: UInt64, stillValid: @escaping () -> Bool,
                       readPassword: () throws -> String) async -> SubmissionResult {
        guard stillValid() else { return .stale }
        guard hasAccessibility else { return .noAccessibility }

        guard let target = await acquireTarget(auditID: auditID, stillValid: stillValid) else {
            if !stillValid() || !lockedSessionMatches(auditID: auditID) { return .stale }
            if !hasAccessibility { return .noAccessibility }
            return .targetNotReady
        }

        let (pid, app, field) = target
        guard stillValid(), hasAccessibility, lockedSessionMatches(auditID: auditID),
              loginWindowPID() == pid,
              let current = focusedSecureField(in: app, pid: pid), CFEqual(current, field),
              isValueSettable(field) else {
            return .stale
        }

        let password: String
        do { password = try readPassword() }
        catch { return .credentialUnavailable }

        guard stillValid(), hasAccessibility, lockedSessionMatches(auditID: auditID),
              loginWindowPID() == pid,
              let verified = focusedSecureField(in: app, pid: pid), CFEqual(verified, field) else {
            return .stale
        }

        let writeStatus = AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, password as CFTypeRef)
        guard writeStatus == .success else {
            clearField(field)
            return .submitFailed
        }

        // Allow loginwindow one runloop cycle to commit the updated field text before pressing Return.
        try? await Task.sleep(for: .milliseconds(35))

        guard stillValid(), hasAccessibility, lockedSessionMatches(auditID: auditID),
              idleModifiersAndButtons(),
              loginWindowPID() == pid,
              let beforeReturn = focusedSecureField(in: app, pid: pid), CFEqual(beforeReturn, field) else {
            clearField(field)
            return .stale
        }

        // macOS 27 loginwindow reports AXConfirm as supported but treats it as a no-op;
        // post one clean Return key while loginwindow's secure field is verified focused.
        guard let source = CGEventSource(stateID: .hidSystemState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Return), keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Return), keyDown: false) else {
            clearField(field)
            return .submitFailed
        }
        keyDown.flags = []
        keyUp.flags = []
        keyDown.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(12))
        keyUp.post(tap: .cghidEventTap)
        return .submitted
    }

    private static func clearField(_ field: AXUIElement) {
        _ = AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, "" as CFTypeRef)
    }

    private static func acquireTarget(auditID: UInt64,
                                      stillValid: () -> Bool) async -> (pid_t, AXUIElement, AXUIElement)? {
        for attempt in 0..<10 {
            guard stillValid(), hasAccessibility, lockedSessionMatches(auditID: auditID) else { return nil }
            if let pid = loginWindowPID() {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.35)
                if let field = readyField(in: app, pid: pid) {
                    return (pid, app, field)
                }
            }
            if attempt < 9 {
                try? await Task.sleep(for: .milliseconds(120))
            }
        }
        return nil
    }

    private static func readyField(in app: AXUIElement, pid: pid_t) -> AXUIElement? {
        if let focused = focusedSecureField(in: app, pid: pid), isValueSettable(focused),
           let rechecked = focusedSecureField(in: app, pid: pid), CFEqual(focused, rechecked) {
            return focused
        }
        // If loginwindow is awake on the lock screen with an unfocused secure field,
        // focus that single loginwindow secure field and re-verify focus ownership.
        if let candidate = findSecureField(in: app, pid: pid) {
            _ = AXUIElementSetAttributeValue(candidate, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            if let focused = focusedSecureField(in: app, pid: pid), CFEqual(focused, candidate),
               isValueSettable(focused) {
                return focused
            }
        }
        return nil
    }

    private static func isValueSettable(_ field: AXUIElement) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(field, kAXValueAttribute as CFString, &settable) == .success
            && settable.boolValue
    }

    private static func idleModifiersAndButtons() -> Bool {
        let disallowed: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
        return NSEvent.pressedMouseButtons == 0 && NSEvent.modifierFlags.intersection(disallowed).isEmpty
    }

    private static func focusedSecureField(in app: AXUIElement, pid: pid_t) -> AXUIElement? {
        guard let raw = metadata(app, kAXFocusedUIElementAttribute),
              CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let element = raw as! AXUIElement
        guard isSecureField(element, ownedBy: pid, requireFocus: true) else { return nil }
        return element
    }

    private static func findSecureField(in app: AXUIElement, pid: pid_t) -> AXUIElement? {
        var roots: [AXUIElement] = []
        for attr in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            if let raw = metadata(app, attr), CFGetTypeID(raw) == AXUIElementGetTypeID() {
                roots.append(raw as! AXUIElement)
            }
        }
        if let rawWindows = metadata(app, kAXWindowsAttribute) as? [Any] {
            for item in rawWindows where CFGetTypeID(item as CFTypeRef) == AXUIElementGetTypeID() {
                roots.append(item as! AXUIElement)
            }
        }
        var queue = roots
        var visited = 0
        var matches: [AXUIElement] = []
        while !queue.isEmpty, visited < 80 {
            let current = queue.removeFirst()
            visited += 1
            var owner: pid_t = 0
            guard AXUIElementGetPid(current, &owner) == .success, owner == pid else { continue }
            if isSecureField(current, ownedBy: pid, requireFocus: false) {
                if !matches.contains(where: { CFEqual($0, current) }) {
                    matches.append(current)
                }
                continue
            }
            if let children = metadata(current, kAXChildrenAttribute) as? [Any] {
                for child in children where CFGetTypeID(child as CFTypeRef) == AXUIElementGetTypeID() {
                    queue.append(child as! AXUIElement)
                }
            }
        }
        return matches.count == 1 ? matches[0] : nil
    }

    private static func isSecureField(_ field: AXUIElement, ownedBy pid: pid_t, requireFocus: Bool) -> Bool {
        var owner: pid_t = 0
        guard AXUIElementGetPid(field, &owner) == .success, owner == pid,
              metadata(field, kAXRoleAttribute) as? String == kAXTextFieldRole,
              metadata(field, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole,
              metadata(field, kAXEnabledAttribute) as? Bool == true else { return false }
        if requireFocus {
            return metadata(field, kAXFocusedAttribute) as? Bool == true
        }
        return true
    }

    private static func lockedSessionMatches(auditID: UInt64) -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              session[kCGSessionLoginDoneKey as String] as? Bool == true,
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              (session[kCGSessionUserIDKey as String] as? NSNumber)?.uint32Value == getuid(),
              (session["kCGSSessionAuditIDKey"] as? NSNumber)?.uint64Value == auditID,
              session["CGSSessionScreenIsLocked"] as? Bool == true else { return false }
        return CGDisplayIsAsleep(CGMainDisplayID()) == 0 || Panel.current().contains(where: {
            CGDisplayIsOnline($0.display) != 0 && CGDisplayIsAsleep($0.display) == 0
        })
    }

    private static func loginWindowPID() -> pid_t? {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.isActive, !front.isTerminated, front.processIdentifier > 0,
              front.bundleIdentifier == "com.apple.loginwindow",
              front.executableURL?.standardizedFileURL.path ==
                "/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow"
        else { return nil }
        return front.processIdentifier
    }

    private static func metadata(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        // Strictly structural/capability attributes only — never read text, values or selections.
        switch attribute {
        case kAXFocusedUIElementAttribute, kAXFocusedWindowAttribute, kAXMainWindowAttribute,
             kAXWindowsAttribute, kAXChildrenAttribute, kAXRoleAttribute, kAXSubroleAttribute,
             kAXFocusedAttribute, kAXEnabledAttribute:
            break
        default:
            return nil
        }
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }
}
