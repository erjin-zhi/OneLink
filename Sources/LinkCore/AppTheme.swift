import Foundation

public enum AppTheme: String, CaseIterable, Sendable {
    case system, light, dark

    private static let key = "appTheme"

    public static func load(from defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .system
    }

    public func save(to defaults: UserDefaults = .standard) {
        if self == .system {
            defaults.removeObject(forKey: Self.key)
        } else {
            defaults.set(rawValue, forKey: Self.key)
        }
    }
}
