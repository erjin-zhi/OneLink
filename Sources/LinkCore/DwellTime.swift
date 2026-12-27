import Foundation

/// The menu, the detector and the status output share a millisecond-precise value.
public struct DwellTime: Equatable {
    public static let standard = DwellTime(milliseconds: 200)
    public static let presets = [100, 200, 300, 500, 1000].map(DwellTime.init(milliseconds:))
    private static let key = "edgeDwellMilliseconds"
    private static let range = 50...5000
    public let milliseconds: Int
    public var seconds: TimeInterval { Double(milliseconds) / 1000 }
    public var text: String { String(seconds) }

    private init(milliseconds: Int) { self.milliseconds = milliseconds }

    public init?(input: String) {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "，", with: ".")
        guard raw.range(of: #"^(?:[0-9]+(?:\.[0-9]{1,3})?|\.[0-9]{1,3})\z"#,
                        options: .regularExpression) != nil,
              let value = Double(raw), (0.05...5.0).contains(value) else { return nil }
        self.init(milliseconds: Int((value * 1000).rounded()))
    }

    public static func load(from defaults: UserDefaults = .standard) -> Self {
        let ms = defaults.integer(forKey: key)
        return range.contains(ms) ? Self(milliseconds: ms) : .standard
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(milliseconds, forKey: Self.key)
    }
}
