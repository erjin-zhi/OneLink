import CryptoKit
import Foundation

/// No credential, password-derived value, free text or input events are part of this protocol.
public enum TouchMessage: Codable, Equatable, Sendable {
    case offer(key: Data?)
    case permission(enabled: Bool)
    case requestAccess(UUID)
    case withdrawAccess(UUID)
    case accessReply(id: UUID, decision: AccessReply)
    case endGrant
    case begin(UUID)
    case challenge(TouchChallenge)
    case proof(id: UUID, signature: Data)
    case cancel(UUID)
    case result(id: UUID, outcome: TouchOutcome)
}

/// Permission to request automatic unlock is independent of any one unlock.
public enum AccessReply: String, Codable, Sendable {
    case approved, declined, unavailable, busy, expired, cancelled

    public var message: String {
        switch self {
        case .approved: return "对方已允许本机通过指纹自动解锁。"
        case .declined: return "对方拒绝了本次授权请求。"
        case .unavailable: return "请解锁两台 Mac，在对方唤邻的设备菜单确认已勾选“允许对方唤醒本机”，再重新申请。"
        case .busy: return "对方正在处理其他授权请求，请稍后重试。"
        case .expired: return "授权请求已超时，请重新申请。"
        case .cancelled: return "本次授权请求已取消。"
        }
    }
}

public enum TouchOutcome: String, Codable, Sendable {
    case notLocked, denied, noAccessibility, credentialUnavailable, targetNotReady,
         submitFailed, unlockFailed, stale, unavailable, busy, awaitingUnlock, unlocked,
         cancelled, expired

    public var message: String {
        switch self {
        case .notLocked: return "对方 Mac 当前不在普通锁屏状态，无需指纹解锁。"
        case .denied: return "本机尚未获得解锁许可，请重新申请指纹授权。"
        case .noAccessibility: return "对方唤邻缺少辅助功能权限，请先在对方 Mac 开启。"
        case .credentialUnavailable: return "对方本机解锁凭据不可用，请在对方 Mac 重新保存登录密码。"
        case .targetNotReady: return "未找到对方锁屏密码框，未填写密码。"
        case .submitFailed: return "对方未能向系统锁屏框提交密码，未自动重试。"
        case .unlockFailed: return "对方已提交一次密码但系统未完成解锁，请检查对方登录密码是否已更改。"
        case .stale: return "连接或锁屏状态已改变，本次请求已失效。"
        case .unavailable: return "暂时无法确认对方 Mac 的锁屏状态。"
        case .busy: return "对方正在处理其他请求，请稍后重试。"
        case .awaitingUnlock: return "已提交解锁，正在等待对方系统进入桌面。"
        case .unlocked: return "系统已确认对方 Mac 已自动解锁。"
        case .cancelled: return "本次指纹解锁已取消。"
        case .expired: return "等待解锁确认已超时，未自动重试。"
        }
    }
}

public struct TouchChallenge: Codable, Equatable, Sendable {
    public let id: UUID
    public let lock: UUID
    public let nonce: Data

    public init(id: UUID, lock: UUID) {
        self.id = id
        self.lock = lock
        nonce = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    /// Authorize one local credential fill-and-confirm for this lock session only.
    /// The versioned purpose excludes older proofs, observation grants and other operations.
    /// All fields have fixed widths. The TLS binding is computed locally and never sent.
    public func payload(controller: UUID, receiver: UUID, binding: Data) -> Data? {
        guard binding.count == 32, nonce.count == 32, controller != receiver else { return nil }
        var data = Data("OneLink/3/unlock-peer-mac\0".utf8)
        for value in [controller, receiver, id, lock] {
            withUnsafeBytes(of: value.uuid) { data.append(contentsOf: $0) }
        }
        data.append(nonce)
        data.append(binding)
        return data
    }
}

/// Owned by the receiving Mac. No remote timestamps are trusted.
public struct TouchTicket {
    public let challenge: TouchChallenge
    private let controller: UUID
    private let receiver: UUID
    private let key: Data
    private let binding: Data
    private let deadline: ContinuousClock.Instant
    private var used = false

    public init(request: UUID, lock: UUID, controller: UUID, receiver: UUID, key: Data, binding: Data,
                now: ContinuousClock.Instant = .now) {
        self.challenge = TouchChallenge(id: request, lock: lock)
        self.controller = controller
        self.receiver = receiver
        self.binding = binding
        self.key = key
        deadline = now + .seconds(15)
    }

    public mutating func consume(id: UUID, signature: Data, lock: UUID?, allowedKey: Data?, binding: Data,
                                 now: ContinuousClock.Instant = .now) -> Bool {
        guard !used else { return false }
        used = true
        guard id == challenge.id, lock == challenge.lock, key == allowedKey, now < deadline,
              self.binding == binding, signature.count == 64,
              let message = challenge.payload(controller: controller, receiver: receiver, binding: binding),
              let publicKey = try? P256.Signing.PublicKey(x963Representation: key),
              let proof = try? P256.Signing.ECDSASignature(rawRepresentation: signature) else { return false }
        return publicKey.isValidSignature(proof, for: message)
    }
}
