import Foundation

public struct RemotePanel: Codable, Equatable, Sendable {
    public let id: String
    public let asleep: Bool

    public init(id: String, asleep: Bool) {
        self.id = id
        self.asleep = asleep
    }
}

public enum RemoteState: String, Codable, Equatable, Sendable {
    case awake, asleep, woken, stillOff
}

public struct Observation: Codable, Equatable, Sendable {
    public let panels: [RemotePanel]
    public let state: RemoteState

    // An empty or invalid snapshot must never count as "all displays asleep".
    public init?(reading panels: [RemotePanel], afterWake: Bool = false) {
        guard !panels.isEmpty, panels.allSatisfy({ UUID(uuidString: $0.id) != nil }) else { return nil }
        self.panels = panels
        let off = panels.allSatisfy(\.asleep)
        state = afterWake ? (off ? .stillOff : .woken) : (off ? .asleep : .awake)
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let panels = try values.decode([RemotePanel].self, forKey: .panels)
        let state = try values.decode(RemoteState.self, forKey: .state)
        guard let reading = Self(reading: panels, afterWake: state == .woken || state == .stillOff),
              reading.state == state else {
            throw DecodingError.dataCorruptedError(forKey: .panels, in: values,
                                                   debugDescription: "Invalid display observation")
        }
        self = reading
    }
}
