import CryptoKit
import Foundation
import LinkCore
import OpenDirectory
import Security

enum AccountPasswordCheck: Equatable {
    case verified
    case invalidPassword
    case indeterminate

    /// Verify against the local directory before saving so a typo is caught in
    /// the authorization dialog rather than failing on the lock screen.
    static func verifyCurrentAccount(_ password: String) -> AccountPasswordCheck {
        guard !password.isEmpty, !password.utf8.contains(0),
              !password.utf8.contains(10), !password.utf8.contains(13) else {
            return .invalidPassword
        }
        let account = NSUserName()
        guard !account.isEmpty else { return .indeterminate }
        for nodeType in [ODNodeType(kODNodeTypeLocalNodes), ODNodeType(kODNodeTypeAuthentication)] {
            do {
                let node = try ODNode(session: .default(), type: nodeType)
                let record = try node.record(withRecordType: kODRecordTypeUsers, name: account, attributes: nil)
                try record.verifyPassword(password)
                return .verified
            } catch let error as NSError {
                if error.code == Int(kODErrorCredentialsInvalid.rawValue) {
                    return .invalidPassword
                }
            }
        }
        return .indeterminate
    }
}

/// Kept exclusively in the receiving user's local login keychain, non-synchronizable,
/// and cryptographically tagged to the local UID, both LinkIdentity IDs and the peer's
/// approved Secure Enclave public key. Never transmitted over any network message.
@MainActor
enum LocalCredential {
    private static func query(_ grant: UUID) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: "app.onelink.wakeneighbor.unlock-credential.\(LinkIdentity.generation)",
         kSecAttrAccount: grant.uuidString,
         kSecAttrSynchronizable: kCFBooleanFalse as Any,
         kSecUseDataProtectionKeychain: false]
    }

    private static func tag(local: UUID, peer: UUID, key: Data) -> Data {
        var data = Data("OneLink/local-unlock/v1/\(getuid())/\(local.uuidString)/\(peer.uuidString)/".utf8)
        data.append(key)
        return Data(SHA256.hash(data: data))
    }

    static func save(local: UUID, peer: UUID, key: Data, password: inout Data) throws -> UUID {
        defer { password.resetBytes(in: password.startIndex..<password.endIndex) }
        guard !password.isEmpty else { throw Problem("请输入当前 Mac 账户的登录密码。") }
        guard password.count <= 512, !password.contains(0), !password.contains(10), !password.contains(13),
              String(data: password, encoding: .utf8) != nil else {
            throw Problem("密码格式无效，请检查是否包含换行或控制字符。")
        }
        let id = UUID()
        var item = query(id)
        item[kSecAttrLabel] = "唤邻 · 本机自动解锁凭据"
        item[kSecAttrGeneric] = tag(local: local, peer: peer, key: key)
        item[kSecValueData] = password
        let status = try KeychainOperation.silent { SecItemAdd(item as CFDictionary, nil) }
        guard status == errSecSuccess else {
            throw Problem("无法将解锁凭据保存到本机登录钥匙串（\(status)）。")
        }
        return id
    }

    /// For a settings screen or preflight, request only the binding attributes.
    /// Presence does not prove that the secret is readable or still correct.
    static func hasMatchingRecord(_ grant: UUID, local: UUID, peer: UUID, key: Data) -> Bool {
        var item = query(grant)
        item[kSecReturnAttributes] = true
        item[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = try? KeychainOperation.silent { SecItemCopyMatching(item as CFDictionary, &result) }
        guard status == errSecSuccess, let attributes = result as? [CFString: Any] else { return false }
        return attributes[kSecAttrGeneric] as? Data == tag(local: local, peer: peer, key: key)
    }

    static func withPassword<T>(_ grant: UUID, local: UUID, peer: UUID, key: Data,
                                body: (String) throws -> T) throws -> T {
        var item = query(grant)
        item[kSecReturnData] = true
        item[kSecReturnAttributes] = true
        item[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = try KeychainOperation.silent { SecItemCopyMatching(item as CFDictionary, &result) }
        guard status == errSecSuccess, let record = result as? [CFString: Any],
              var value = record[kSecValueData] as? Data else {
            throw Problem(TouchOutcome.credentialUnavailable.message)
        }
        defer { value.resetBytes(in: value.startIndex..<value.endIndex) }
        guard record[kSecAttrGeneric] as? Data == tag(local: local, peer: peer, key: key),
              !value.isEmpty, !value.contains(0),
              let text = String(data: value, encoding: .utf8), !text.isEmpty else {
            throw Problem(TouchOutcome.credentialUnavailable.message)
        }
        return try body(text)
    }

    static func delete(_ grant: UUID) throws {
        let status = try KeychainOperation.silent { SecItemDelete(query(grant) as CFDictionary) }
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Problem("已撤销授权，但本机钥匙串凭据删除失败（\(status)）。")
        }
    }
}
