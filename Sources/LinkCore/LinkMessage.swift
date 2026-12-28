import Foundation

// These are the only operations on the wire. No strings are interpreted as commands.
public enum LinkMessage: Codable, Equatable {
    // Optional so an older peer can keep using wake while the two apps are updated.
    case hello(name: String, pairing: Bool, supportsLock: Bool? = nil)
    case screenLock(ScreenLockMessage)
    case touch(TouchMessage)
    case confirm
    case forgotten
    case screens(Observation)
    case request(id: UUID, wake: Bool)
    case reply(id: UUID, reading: Observation)
    case failure(id: UUID, reason: Failure)

    public enum Failure: String, Codable {
        case denied, unavailable, busy
        public var message: String {
            switch self {
            case .denied: return "对方未允许这台 Mac 唤醒屏幕。"
            case .unavailable: return "无法读取对方屏幕，请检查显示器和当前登录账户。"
            case .busy: return "对方正在处理请求，请稍后再试。"
            }
        }
    }
}

/// Newline-delimited JSON. Reject oversized frames before decoding and support split/coalesced reads.
public struct LinkBuffer {
    public static let limit = 8192
    private var pending = Data()
    public init() {}

    public enum InvalidFrame: Error { case tooLarge }
    public static func encode(_ message: LinkMessage) throws -> Data {
        var data = try JSONEncoder().encode(message)
        guard data.count <= limit else { throw InvalidFrame.tooLarge }
        data.append(10)
        return data
    }

    public mutating func receive(_ data: Data) throws -> [LinkMessage] {
        var messages: [LinkMessage] = []
        for chunk in data.split(separator: 10, omittingEmptySubsequences: false).enumerated() {
            if chunk.offset > 0 {
                messages.append(try JSONDecoder().decode(LinkMessage.self, from: pending))
                pending.removeAll(keepingCapacity: true)
            }
            guard pending.count + chunk.element.count <= Self.limit else { throw InvalidFrame.tooLarge }
            pending.append(chunk.element)
        }
        return messages
    }
}

public struct PairApproval {
    private var local = false
    private var remote = false
    public var complete: Bool { local && remote }
    public init() {}
    public mutating func acceptLocal() { local = true }
    public mutating func acceptRemote() { remote = true }
}
