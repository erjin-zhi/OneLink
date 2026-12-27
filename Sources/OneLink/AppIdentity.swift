import AppKit
import LinkCore

enum AppIdentity {
    // Read the packaged artwork directly. The system's cached default alert
    // icon can belong to a previous installation with the same bundle ID.
    private static func load(_ key: String) -> NSImage? {
        let bundle = Bundle.main
        guard let file = bundle.object(forInfoDictionaryKey: key) as? String,
              let url = bundle.url(forResource: file, withExtension: nil) else { return nil }
        return NSImage(contentsOf: url)
    }

    private static let light = load("CFBundleIconFile") ?? NSApp.applicationIconImage!
    private static let dark = load("OneLinkDarkIconFile") ?? light

    static func isDark(_ appearance: NSAppearance) -> Bool {
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static var icon: NSImage { artwork(dark: isDark(NSApp.effectiveAppearance)) }
    static func artwork(dark: Bool) -> NSImage { dark ? self.dark : light }

    // Menu-bar symbols carry live state and stay legible on either background.
    static func statusImage(paused: Bool, busy: Bool, hasNotice: Bool) -> NSImage? {
        let symbol = paused ? "pause.circle" : busy ? "bolt.horizontal.circle.fill" :
            hasNotice ? "exclamationmark.circle" : "display.2"
        return NSImage(systemSymbolName: symbol, accessibilityDescription: "唤邻")
            ?? NSImage(systemSymbolName: "display", accessibilityDescription: "唤邻")
    }

    static func makeAlert() -> NSAlert {
        let alert = NSAlert()
        alert.icon = icon
        return alert
    }
}

extension AppTheme {
    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}
