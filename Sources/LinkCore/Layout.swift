import Foundation

public struct LinkPosition: Equatable {
    public let screenID: String
    public let peerID: String
    public let peerScreenID: String
    public let edge: Edge
    public let fraction: Double

    public init(screenID: String, peerID: String, peerScreenID: String, edge: Edge, fraction: Double) {
        self.screenID = screenID
        self.peerID = peerID
        self.peerScreenID = peerScreenID
        self.edge = edge
        self.fraction = fraction
    }
}

/// Universal Control remembers the last arrangement while a peer sleeps.
/// This preference is undocumented. Ignore unrecognized formats and let
/// the caller fall back to manual placement. No system settings are written.
public enum LinkLayout {
    private static let zeroID = "00000000-0000-0000-0000-000000000000"

    public static func read(localScreens: [String]) -> [LinkPosition] {
        guard let data = CFPreferencesCopyValue("Configuration" as CFString,
                                                "com.apple.universalcontrol" as CFString,
                                                kCFPreferencesCurrentUser,
                                                kCFPreferencesCurrentHost) as? Data else { return [] }
        return decode(data, localScreens: localScreens)
    }

    static func decode(_ data: Data, localScreens: [String]) -> [LinkPosition] {
        let screens = Set(localScreens.map { $0.uppercased() }).subtracting([zeroID])
        // Read only the head. Older nodes can link the same device to a different edge.
        guard !screens.isEmpty,
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              root["vers"] as? Int == 3,
              let head = root["head"] as? Data, !head.isEmpty,
              let heap = root["heap"] as? [Any],
              let node = heap.lazy.compactMap({ $0 as? [Any] }).first(where: { $0.first as? Data == head }),
              node.count >= 4, let parents = node[2] as? Int, (0...node.count - 4).contains(parents),
              let count = node[3 + parents] as? Int, count == node.count - 4 - parents else { return [] }

        return node.suffix(count).compactMap { item in
            // Each v3 link contains a timestamp, the edge at A, two device/display
            // UUID pairs, and two normalized anchors stored as unsigned 16-bit integers.
            guard let row = item as? [Any], row.count == 8,
                  let side = row[1] as? Int, (0...3).contains(side),
                  let a = uuid(row[2]), let aDisplay = uuid(row[3]),
                  let b = uuid(row[4]), let bDisplay = uuid(row[5]),
                  a != b, a != zeroID, b != zeroID,
                  let aAnchor = row[6] as? UInt16, let bAnchor = row[7] as? UInt16 else { return nil }
            let localIsA = screens.contains(aDisplay)
            guard localIsA != screens.contains(bDisplay) else { return nil }
            // The observed left/right values match SwiftUI's Edge order.
            // Vertical values follow that order, pending a physical vertical test.
            let edges: [Edge] = [.top, .left, .bottom, .right]
            return LinkPosition(screenID: localIsA ? aDisplay : bDisplay,
                                peerID: localIsA ? b : a,
                                peerScreenID: localIsA ? bDisplay : aDisplay,
                                edge: edges[localIsA ? side : (side + 2) % 4],
                                fraction: Double(localIsA ? aAnchor : bAnchor) / Double(UInt16.max))
        }
    }

    private static func uuid(_ value: Any) -> String? {
        guard let text = value as? String else { return nil }
        return UUID(uuidString: text)?.uuidString
    }
}
