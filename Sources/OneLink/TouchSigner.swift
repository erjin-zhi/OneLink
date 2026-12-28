import CryptoKit
import Foundation
import LocalAuthentication
import LinkCore
import Security

/// A separate identity from the network key. Only the Secure Enclave can
/// sign, and only an explicit, fresh Touch ID evaluation may authorize it.
@MainActor
final class TouchSigner {
    private typealias Key = SecureEnclave.P256.Signing.PrivateKey
    private var active: LAContext?

    enum Failure: LocalizedError {
        case unavailable, busy, cancelled, denied, invalidKey, keychain(OSStatus)

        var errorDescription: String? {
            switch self {
            case .unavailable: return "本机 Touch ID 不可用。请检查指纹设置和安全隔区。"
            case .busy: return "另一项指纹验证正在进行。"
            case .cancelled: return "已取消本次指纹授权。"
            case .denied: return "Touch ID 未通过，本次操作未获授权。"
            case .invalidKey: return "无法使用指纹密钥。若已更改指纹，请重置密钥并重新授权。"
            case .keychain(let status): return "无法访问唤邻的指纹密钥（\(status)），请检查登录钥匙串。"
            }
        }
    }

    init() {}

    // Registration is the only operation allowed to create a new key.
    func publicKey() throws -> Data {
        let context = try makeContext()
        defer { context.invalidate() }
        context.interactionNotAllowed = true
        if let data = try read() {
            return try restore(data, context: context).publicKey.x963Representation
        }
        guard let acl = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                       [.privateKeyUsage, .biometryCurrentSet], nil)
        else { throw Failure.invalidKey }
        let key: Key
        do {
            key = try Key(compactRepresentable: false, accessControl: acl, authenticationContext: context)
        } catch { throw Failure.invalidKey }
        var item = query
        item[kSecAttrLabel] = "唤邻 · Touch ID 签名密钥"
        item[kSecValueData] = key.dataRepresentation
        let status = try KeychainOperation.silent { SecItemAdd(item as CFDictionary, nil) }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
        return key.publicKey.x963Representation
    }

    func sign(_ payload: Data, peerName: String) async throws -> Data {
        guard !Task.isCancelled else { throw Failure.cancelled }
        let context = try makeContext()
        active = context
        defer {
            context.invalidate()
            if active === context { active = nil }
        }
        guard let data = try read() else { throw Failure.invalidKey }
        context.interactionNotAllowed = true
        let key = try restore(data, context: context)
        let name = String(peerName.unicodeScalars.filter {
            !$0.properties.isBidiControl && !CharacterSet.controlCharacters.contains($0)
                && !CharacterSet.newlines.contains($0) && $0 != "「" && $0 != "」"
        }.prefix(48)).trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !payload.isEmpty else { throw Failure.denied }

        let reason = "通过指纹自动解锁「\(name)」的屏幕"
        context.interactionNotAllowed = false
        do {
            try await withTaskCancellationHandler {
                guard try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                                       localizedReason: reason) else { throw Failure.denied }
            } onCancel: {
                context.invalidate()
            }
        } catch {
            if Task.isCancelled || active !== context { throw Failure.cancelled }
            switch (error as? LAError)?.code {
            case .appCancel, .systemCancel, .userCancel, .userFallback: throw Failure.cancelled
            default: throw Failure.denied
            }
        }
        guard active === context, !Task.isCancelled else { throw Failure.cancelled }
        // The same context must satisfy the key's biometric ACL without a
        // second prompt. Never downgrade to another key or authentication type.
        context.interactionNotAllowed = true
        let signature: Data
        do { signature = try key.signature(for: payload).rawRepresentation }
        catch { throw Failure.invalidKey }
        guard !Task.isCancelled else { throw Failure.cancelled }
        return signature
    }

    func cancel() {
        active?.invalidate()
        active = nil
    }

    func reset() throws {
        cancel()
        let status = try KeychainOperation.silent { SecItemDelete(query as CFDictionary) }
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain(status) }
    }

    private func makeContext() throws -> LAContext {
        guard active == nil else { throw Failure.busy }
        let context = LAContext()
        context.localizedFallbackTitle = ""
        context.touchIDAuthenticationAllowableReuseDuration = 0
        guard SecureEnclave.isAvailable,
              context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil),
              context.biometryType == .touchID else { throw Failure.unavailable }
        return context
    }

    private func restore(_ data: Data, context: LAContext) throws -> Key {
        do { return try Key(dataRepresentation: data, authenticationContext: context) }
        catch { throw Failure.invalidKey }
    }

    // The login keychain holds only CryptoKit's hardware-bound, opaque blob.
    // No synchronizable item, raw key or authentication result is persisted.
    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: "app.onelink.wakeneighbor.touch-signing.\(LinkIdentity.generation)",
         kSecAttrAccount: "SecureEnclave.P256.Signing",
         kSecUseDataProtectionKeychain: false]
    }

    private func read() throws -> Data? {
        var request = query
        request[kSecReturnData] = true
        request[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = try KeychainOperation.silent { SecItemCopyMatching(request as CFDictionary, &result) }
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
        guard let data = result as? Data, !data.isEmpty else { throw Failure.invalidKey }
        return data
    }

}

@MainActor
enum KeychainOperation {
    // LAContext.interactionNotAllowed alone cannot suppress legacy login
    // keychain ACL dialogs. Scope this setting to a single synchronous call.
    static func silent(_ body: () -> OSStatus) throws -> OSStatus {
        var allowed = DarwinBoolean(false)
        let status = SecKeychainGetUserInteractionAllowed(&allowed)
        guard status == errSecSuccess else { throw TouchSigner.Failure.keychain(status) }
        guard allowed.boolValue else { return body() }
        let disable = SecKeychainSetUserInteractionAllowed(false)
        guard disable == errSecSuccess else { throw TouchSigner.Failure.keychain(disable) }
        defer { SecKeychainSetUserInteractionAllowed(true) }
        return body()
    }
}
