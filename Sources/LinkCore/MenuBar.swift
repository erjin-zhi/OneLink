import Foundation

/// The status menu deep-links to OneLink's download and source links.
/// The window footer opens the full catalog, even when the status item is hidden.
package enum AppPage: String, CaseIterable {
    case catalog = "https://erjin-zhi.github.io/apps/"
    case oneLink = "https://erjin-zhi.github.io/apps/#onelink"

    package var url: URL { URL(string: rawValue)! }
}

/// Hiding the status item and choosing its artwork are independent preferences.
package enum MenuIconStyle: String, CaseIterable {
    case owl, classic

    private static let key = "menuBarIconStyle"

    package static func load(from defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .owl
    }

    package func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.key)
    }
}

/// A menu always addresses the device that was displayed when it opened.
/// Names can be identical, and long names should not stretch the entire menu.
package struct WakeShortcut: Equatable {
    package let id: UUID
    package let name: String
    package let fullName: String
    package let title: String
    package let lockTitle: String

    package static func items(for devices: [Neighbor], fitName: (String) -> String = { $0 }) -> [Self] {
        let labels = devices.map { device in
            let name = device.name
            return fitName(name.count <= 22 ? name : "\(name.prefix(13))…\(name.suffix(8))")
        }
        let groups = Dictionary(grouping: zip(devices, labels), by: { $0.1 })
        return zip(devices, labels).map { device, label in
            let others = groups[label, default: []].map { $0.0.id }.filter { $0 != device.id }
            var suffix = ""
            if !others.isEmpty {
                var length = 6
                let id = device.id.uuidString
                while length < id.count && others.contains(where: { $0.uuidString.hasPrefix(id.prefix(length)) }) {
                    length += 1
                }
                suffix = " · \(id.prefix(length))"
            }
            let name = label + suffix
            let target = devices.count == 1 ? "" : " · \(name)"
            return Self(id: device.id, name: name, fullName: device.name + suffix,
                        title: "立即唤醒" + target, lockTitle: "立即锁定" + target)
        }
    }
}
