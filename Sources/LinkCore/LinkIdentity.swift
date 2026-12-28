import CryptoKit
import Foundation
import Network
import Security
import X509

public enum IdentityError: LocalizedError {
    case keychain(OSStatus), invalid
    public var errorDescription: String? {
        switch self {
        case .keychain(let code): return "无法使用唤邻的设备密钥（\(code)），请检查登录钥匙串。"
        case .invalid: return "无法创建唤邻的设备身份。"
        }
    }
}

/// The Bonjour ID is a discovery hint. Paired sessions always pin the entire public key.
public final class LinkIdentity {
    public let id: UUID
    private let identity: sec_identity_t
    // The pairing store and its local TLS identity share a generation.
    private static let generationKey = "releaseIdentity"
    package static var generation: String { generation(in: .standard) }

    static func generation(in defaults: UserDefaults) -> String {
        guard let raw = defaults.string(forKey: generationKey),
              let id = UUID(uuidString: raw) else { return "release1" }
        return id.uuidString
    }

    // An ad-hoc signature change can make a previous key inaccessible. Only switch
    // stores after explicit confirmation and successful creation of a new identity.
    package static func startOver() throws -> LinkIdentity {
        try createGeneration(in: .standard, load: load(generation:))
    }

    static func createGeneration(in defaults: UserDefaults,
                                 load: (String) throws -> LinkIdentity) rethrows -> LinkIdentity {
        let next = UUID().uuidString
        let identity = try load(next)
        defaults.set(next, forKey: generationKey)
        return identity
    }

    static func identifier(for publicKey: Data) -> UUID {
        let bytes = Array(SHA256.hash(data: publicKey).prefix(16))
        return UUID(uuid: bytes.withUnsafeBytes { $0.loadUnaligned(as: uuid_t.self) })
    }

    /// Use the macOS login keychain. Never silently replace an inaccessible identity.
    public static func load() throws -> LinkIdentity { try load(generation: generation) }

    private static func load(generation: String) throws -> LinkIdentity {
        // Startup must never display a request to export an identity. An ACL failure
        // is a recoverable setup problem, not permission to select a different key.
        var previous = DarwinBoolean(false)
        let readStatus = SecKeychainGetUserInteractionAllowed(&previous)
        guard readStatus == errSecSuccess else { throw IdentityError.keychain(readStatus) }
        let status = SecKeychainSetUserInteractionAllowed(false)
        guard status == errSecSuccess else { throw IdentityError.keychain(status) }
        defer { SecKeychainSetUserInteractionAllowed(previous.boolValue) }
        do { return try loadLocal(tag: Data("app.onelink.wakeneighbor.tls.\(generation)".utf8)) }
        catch let failure as IdentityError { throw failure }
        catch { throw IdentityError.invalid }
    }

    private static func loadLocal(tag: Data) throws -> LinkIdentity {
        let query: [CFString: Any] = [
            kSecClass: kSecClassKey, kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate, kSecAttrApplicationTag: tag,
            kSecMatchLimit: kSecMatchLimitOne, kSecReturnRef: true
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let item, CFGetTypeID(item) == SecKeyGetTypeID() {
            return try LinkIdentity(key: item as! SecKey)
        }
        guard status == errSecItemNotFound else { throw IdentityError.keychain(status) }
        return try LinkIdentity(key: generate(tag: tag))
    }

    static func generate(tag: Data? = nil) throws -> SecKey {
        var attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256
        ]
        if let tag {
            // The login keychain uses the ACL descriptor for its prompts, independently
            // of the visible item label. nil limits initial trust to this creating app.
            let label = "唤邻 · 本机直连身份（TLS）"
            var access: SecAccess?
            let result = SecAccessCreate(label as CFString, nil, &access)
            guard result == errSecSuccess, let access else { throw IdentityError.keychain(result) }
            // SecKeyCreateRandomKey ignores access placed only under kSecPrivateKeyAttrs.
            attributes[kSecAttrAccess] = access
            attributes[kSecAttrLabel] = label
            attributes[kSecPrivateKeyAttrs] = [
                kSecAttrApplicationTag: tag, kSecAttrLabel: label,
                kSecAttrIsPermanent: true, kSecAttrIsExtractable: false
            ] as [CFString: Any]
        }
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw IdentityError.keychain(OSStatus(error?.takeRetainedValue()._code ?? Int(errSecInternalError)))
        }
        return key
    }

    init(key: SecKey) throws {
        guard let publicKey = SecKeyCopyPublicKey(key),
              let bytes = SecKeyCopyExternalRepresentation(publicKey, nil) as Data? else { throw IdentityError.invalid }
        id = Self.identifier(for: bytes)
        let signingKey = try Certificate.PrivateKey(key)
        let subject = try DistinguishedName { CommonName("OneLink") }
        let cert = try Certificate(version: .v3, serialNumber: .init(), publicKey: signingKey.publicKey,
            notValidBefore: Date().addingTimeInterval(-86400), notValidAfter: Date().addingTimeInterval(365 * 86400),
            issuer: subject, subject: subject, signatureAlgorithm: .ecdsaWithSHA256,
            extensions: try Certificate.Extensions { Critical(KeyUsage(digitalSignature: true)) },
            issuerPrivateKey: signingKey)
        guard let host = SecIdentityCreate(nil, try SecCertificate.makeWithCertificate(cert), key),
              let tls = sec_identity_create(host) else { throw IdentityError.invalid }
        identity = tls
    }

    private static func peerKey(_ certificate: SecCertificate) -> Data? {
        guard let key = SecCertificateCopyKey(certificate),
              let bytes = SecKeyCopyExternalRepresentation(key, nil) as Data?,
              (try? P256.Signing.PublicKey(x963Representation: bytes)) != nil else { return nil }
        return bytes
    }

    public func parameters(expectedID: UUID? = nil) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv13)
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        sec_protocol_options_set_local_identity(options, identity)
        sec_protocol_options_set_peer_authentication_required(options, true)
        sec_protocol_options_add_tls_application_protocol(options, "onelink/2")
        // TLS verifies possession. Only an explicit two-sided pairing can turn a new key into a trusted peer.
        sec_protocol_options_set_verify_block(options, { [id] _, trust, complete in
            let ref = sec_trust_copy_ref(trust).takeRetainedValue()
            guard let chain = SecTrustCopyCertificateChain(ref) as? [SecCertificate],
                  chain.count == 1, let leaf = chain.first, let key = Self.peerKey(leaf),
                  let cert = try? Certificate(leaf), cert.subject == cert.issuer,
                  cert.publicKey.isValidSignature(cert.signature, for: cert),
                  cert.notValidBefore <= Date(), cert.notValidAfter >= Date() else { complete(false); return }
            let remote = Self.identifier(for: key)
            complete(remote != id && (expectedID == nil || remote == expectedID))
        }, .global(qos: .userInitiated))
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 20
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3
        tcp.connectionTimeout = 6
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.includePeerToPeer = false
        parameters.acceptLocalOnly = true
        return parameters
    }

    public static func authorizationBinding(on connection: NWConnection) -> Data? {
        let label = "EXPORTER-OneLink-touch-v2"
        guard let tls = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata,
              let binding = sec_protocol_metadata_create_secret(tls.securityProtocolMetadata,
                  label.utf8.count, label, 32) else { return nil }
        return Data(binding as DispatchData)
    }

    /// Only read metadata from this particular ready connection, never from a shared listener callback.
    public static func peer(on connection: NWConnection) -> (key: Data, code: String)? {
        guard let tls = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else { return nil }
        let metadata = tls.securityProtocolMetadata
        var leaf: SecCertificate?
        sec_protocol_metadata_access_peer_certificate_chain(metadata) { certificate in
            if leaf == nil { leaf = sec_certificate_copy_ref(certificate).takeRetainedValue() }
        }
        // A different handshake, including a TLS relay terminating two sessions, gets a different code.
        let label = "EXPORTER-OneLink-pair-v1"
        guard let leaf, let key = peerKey(leaf),
              let binding = sec_protocol_metadata_create_secret(metadata, label.utf8.count, label, 8) else { return nil }
        let value = Data(binding as DispatchData).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        return (key, String(format: "%06d", Int(value % 1_000_000)))
    }
}
