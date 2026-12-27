import AppKit
import ApplicationServices
import LinkCore

struct Panel {
    let id: String
    let frame: CGRect
    let name: String
    let display: CGDirectDisplayID

    static func current() -> [Panel] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else { return nil }
            return Panel(id: CFUUIDCreateString(nil, uuid) as String, frame: screen.frame,
                         name: screen.localizedName, display: number)
        }
    }
    static var sessionAvailable: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool != true &&
               session["kCGSSessionOnConsoleKey"] as? Bool != false
    }
}

extension Edge {
    var label: String {
        switch self {
        case .left: return "左侧"
        case .right: return "右侧"
        case .top: return "上方"
        case .bottom: return "下方"
        }
    }
    var symbol: String {
        switch self {
        case .left: return "arrow.left"
        case .right: return "arrow.right"
        case .top: return "arrow.up"
        case .bottom: return "arrow.down"
        }
    }
}

enum Store {
    // Never transfer trust or credential references across identity generations.
    private static var key: String { "directMacs.\(LinkIdentity.generation)" }
    static var hasPreviousPairing: Bool {
        (1...4).contains { UserDefaults.standard.data(forKey: "directMacs.v\($0)") != nil }
    }
    static var neighbors: [Neighbor] {
        get {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let items = try? JSONDecoder().decode([Neighbor].self, from: data) else { return [] }
            return items.filter(\.isValid)
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: key)
            }
        }
    }
    static func prepare(_ device: Neighbor, reading: Observation, panels: [Panel]) -> Neighbor {
        var result = device
        result.screenIDs = reading.panels.map { $0.id.uppercased() }
        result.learn(in: LinkLayout.read(localScreens: panels.map(\.id)))
        return result
    }
}
