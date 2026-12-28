import Foundation

public struct TouchGrant: Codable, Equatable, Sendable {
    public let key: Data
    public let credentialID: UUID
    public let grantedAt: Date

    public init(key: Data, credentialID: UUID, grantedAt: Date = Date()) {
        self.key = key
        self.credentialID = credentialID
        self.grantedAt = grantedAt
    }
}

public struct Neighbor: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let publicKey: Data
    public var allowsWake = true
    // Older records have no lock consent. Never derive it from wake or Touch ID.
    private var lockConsent: Bool?
    public var allowsLock: Bool {
        get { lockConsent == true }
        set { lockConsent = newValue ? true : nil }
    }
    public var touchGrant: TouchGrant?
    public var touchOnWake: Bool?
    public var manualEdge: Edge?
    public var screenIDs: [String] = []
    public var peerID: String?

    // Keep pairing and edge preferences, never inherit legacy test or
    // observation-only consent when switching to automatic local unlock.
    private enum CodingKeys: String, CodingKey {
        case id, name, publicKey, allowsWake, manualEdge, screenIDs, peerID
        case lockConsent = "allowsLock"
        case touchGrant = "unlockGrant"
        case touchOnWake = "unlockOnWake"
    }

    public init(name: String, publicKey: Data) {
        id = LinkIdentity.identifier(for: publicKey)
        self.name = Neighbor.displayName(name)
        self.publicKey = publicKey
    }

    public var isValid: Bool {
        publicKey.count == 65 && id == LinkIdentity.identifier(for: publicKey)
            && name == Self.displayName(name)
    }

    public static func displayName(_ raw: String) -> String {
        let safe = raw.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0)
                && !$0.properties.isBidiControl
        }
        let name = String(safe.prefix(48)).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Mac" : name
    }

    /// Match a peer by its UC identity after pairing. Initially we know only display IDs.
    public func positions(in layout: [LinkPosition]) -> [LinkPosition] {
        if let peerID { return layout.filter { $0.peerID == peerID } }
        let matches = layout.filter {
            $0.peerScreenID != "00000000-0000-0000-0000-000000000000" && screenIDs.contains($0.peerScreenID)
        }
        guard Set(matches.map(\.peerID)).count == 1 else { return [] }
        return matches
    }

    public mutating func learn(in layout: [LinkPosition]) {
        let matches = Set(positions(in: layout).map(\.peerID))
        if matches.count == 1 { peerID = matches.first }
    }
}

public enum Route {
    case none
    case ambiguous
    case target(Neighbor)

    public static func resolve(_ hit: EdgeHit, screens: [String], layout: [LinkPosition],
                               neighbors: [Neighbor]) -> Route {
        guard screens.indices.contains(hit.screen) else { return .none }
        var candidates: [(neighbor: Neighbor, distance: Double)] = []
        for device in neighbors {
            if let edge = device.manualEdge {
                if edge == hit.edge { candidates.append((device, 0)) }
                continue
            }
            let distances = device.positions(in: layout)
                .filter { $0.screenID == screens[hit.screen] && $0.edge == hit.edge }
                .map { abs($0.fraction - hit.fraction) }
            if let closest = distances.min() { candidates.append((device, closest)) }
        }
        candidates.sort { $0.distance < $1.distance }
        guard let first = candidates.first else { return .none }
        if candidates.count > 1 {
            // A manual override spans the whole edge, so there is no anchor to compare.
            if candidates.contains(where: { $0.neighbor.manualEdge != nil })
                || candidates[1].distance - first.distance < 0.01 { return .ambiguous }
        }
        return .target(first.neighbor)
    }
}
