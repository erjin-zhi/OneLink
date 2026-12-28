import Foundation

/// One shared, dismissible message for the status item and settings window.
/// All calls are on the main thread, including while AppKit tracks a menu.
public final class TransientNotice {
    public enum Kind {
        case information, success, warning

        package var symbol: String {
            switch self {
            case .information: return "info.circle"
            case .success: return "checkmark.circle"
            case .warning: return "exclamationmark.triangle"
            }
        }
    }

    public private(set) var text: String?
    public private(set) var menuTitle: String?
    public private(set) var kind: Kind = .information
    public var onChange: (() -> Void)?
    private var timer: Timer?

    public init() {}

    public func show(_ message: String, kind: Kind = .information, menuTitle: String? = nil, duration: TimeInterval = 6) {
        timer?.invalidate()
        text = message
        self.kind = kind
        self.menuTitle = menuTitle
        let expiration = Timer(timeInterval: duration, repeats: false) { [weak self] expired in
            guard let self, self.timer === expired else { return }
            self.clear()
        }
        timer = expiration
        RunLoop.main.add(expiration, forMode: .common)
        onChange?()
    }

    public func clear() {
        guard text != nil else { return }
        timer?.invalidate()
        timer = nil
        text = nil
        kind = .information
        menuTitle = nil
        onChange?()
    }

    deinit { timer?.invalidate() }
}
