import AppKit
import ApplicationServices

/// Resolve only Finder's Apple > Lock Screen menu item, independently of the
/// foreground application and the UI language. No keyboard events or fallback.
@MainActor
struct SystemLockMenu {
    private let finder: NSRunningApplication
    private let item: AXUIElement

    private static func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        AXUIElementSetMessagingTimeout(element, 0.25)
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    static func find() -> SystemLockMenu? {
        guard AXIsProcessTrusted(),
              let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder")
                .first(where: { !$0.isTerminated && $0.executableURL?.path == "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder" })
        else { return nil }
        let root = AXUIElementCreateApplication(finder.processIdentifier)
        guard let bar = value(root, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let apple = children(bar as! AXUIElement).first,
              value(apple, kAXRoleAttribute) as? String == kAXMenuBarItemRole,
              let menu = children(apple).first, value(menu, kAXRoleAttribute) as? String == kAXMenuRole
        else { return nil }
        let deadline = ContinuousClock.now + .milliseconds(600)
        let entries = children(menu)
        guard entries.count <= 64 else { return nil }
        for item in entries {
            guard ContinuousClock.now < deadline else { return nil }
            // This is an AXIdentifier read from the system UI, never a selector invocation.
            guard value(item, kAXIdentifierAttribute) as? String == "_lockScreenRequested:" else { continue }
            let target = Self(finder: finder, item: item)
            return target.isValid ? target : nil
        }
        return nil
    }

    private var isValid: Bool {
        var owner: pid_t = 0
        var actions: CFArray?
        guard !finder.isTerminated, AXUIElementGetPid(item, &owner) == .success, owner == finder.processIdentifier,
              Self.value(item, kAXRoleAttribute) as? String == kAXMenuItemRole,
              Self.value(item, kAXIdentifierAttribute) as? String == "_lockScreenRequested:",
              Self.value(item, kAXEnabledAttribute) as? Bool == true,
              (Self.value(item, kAXMenuItemCmdCharAttribute) as? String)?.lowercased() == "q",
              (Self.value(item, kAXMenuItemCmdModifiersAttribute) as? NSNumber)?.uint32Value == AXMenuItemModifiers.control.rawValue,
              AXUIElementCopyActionNames(item, &actions) == .success,
              (actions as? [String])?.contains(kAXPressAction) == true else { return false }
        return true
    }

    func press() -> AXError {
        guard isValid else { return .invalidUIElement }
        return AXUIElementPerformAction(item, kAXPressAction as CFString)
    }
}
