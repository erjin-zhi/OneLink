import CryptoKit
import Foundation
import XCTest
import LinkCore

final class TouchAuthorizationTests: XCTestCase {
    private let signer = P256.Signing.PrivateKey()
    private var key: Data { signer.publicKey.x963Representation }
    private let controller = UUID(), receiver = UUID(), request = UUID(), lock = UUID()
    private let binding = Data(repeating: 0x42, count: 32)
    private let now = ContinuousClock.now

    private func ticket() -> TouchTicket {
        TouchTicket(request: request, lock: lock, controller: controller, receiver: receiver,
                    key: key, binding: binding, now: now)
    }

    private func proof(_ challenge: TouchChallenge) throws -> Data {
        let payload = try XCTUnwrap(challenge.payload(controller: controller, receiver: receiver, binding: binding))
        return try signer.signature(for: payload).rawRepresentation
    }

    func testValidProofExpiresAtFifteenSecondsAndCannotBeReplayed() throws {
        var valid = ticket()
        let signature = try proof(valid.challenge)
        XCTAssertEqual(signature.count, 64)
        var expired = valid
        XCTAssertTrue(valid.consume(id: request, signature: signature, lock: lock, allowedKey: key,
                                    binding: binding, now: now + .milliseconds(14_999)))
        XCTAssertFalse(valid.consume(id: request, signature: signature, lock: lock, allowedKey: key,
                                     binding: binding, now: now + .milliseconds(14_999)))
        XCTAssertFalse(expired.consume(id: request, signature: signature, lock: lock, allowedKey: key,
                                       binding: binding, now: now + .seconds(15)))
    }

    func testSignedPayloadBindsBothRolesAndConnection() throws {
        let original = ticket()
        let challenge = original.challenge
        let otherBinding = Data(repeating: 0x43, count: 32)
        let alternatives = [
            challenge.payload(controller: receiver, receiver: controller, binding: binding),
            challenge.payload(controller: UUID(), receiver: receiver, binding: binding),
            challenge.payload(controller: controller, receiver: UUID(), binding: binding),
            challenge.payload(controller: controller, receiver: receiver, binding: otherBinding)
        ]
        for variant in alternatives {
            var pending = original
            let signature = try signer.signature(for: XCTUnwrap(variant)).rawRepresentation
            XCTAssertFalse(pending.consume(id: request, signature: signature, lock: lock,
                                           allowedKey: key, binding: binding, now: now))
        }
        XCTAssertNil(challenge.payload(controller: receiver, receiver: receiver, binding: binding))
        XCTAssertNil(challenge.payload(controller: controller, receiver: receiver, binding: Data()))
    }

    func testProofIsSpecificToThisAutomaticUnlockOperation() throws {
        let original = ticket()
        let challenge = original.challenge
        var fields = Data()
        for value in [controller, receiver, request, lock] {
            withUnsafeBytes(of: value.uuid) { fields.append(contentsOf: $0) }
        }
        fields.append(challenge.nonce)
        fields.append(binding)
        let payload = try XCTUnwrap(challenge.payload(controller: controller, receiver: receiver, binding: binding))
        XCTAssertEqual(payload, Data("OneLink/3/unlock-peer-mac\0".utf8) + fields)
        let signature = try signer.signature(for: payload)
        for purpose in [
            "OneLink/1/local-credential-check",
            "OneLink/2/grant-access",
            "OneLink/2/unlock",
            "OneLink/2/confirm-system-unlock-state"
        ] {
            let other = Data((purpose + "\0").utf8) + fields
            XCTAssertFalse(signer.publicKey.isValidSignature(signature, for: other))
            let foreignProof = try signer.signature(for: other).rawRepresentation
            var pending = original
            XCTAssertFalse(pending.consume(id: request, signature: foreignProof, lock: lock,
                                           allowedKey: key, binding: binding, now: now))
        }
    }

    func testRepeatedRequestUsesNewNonceAndRejectsOldProof() throws {
        let old = ticket()
        var next = ticket()
        XCTAssertEqual(old.challenge.nonce.count, 32)
        XCTAssertNotEqual(old.challenge.nonce, next.challenge.nonce)
        XCTAssertFalse(next.consume(id: request, signature: try proof(old.challenge), lock: lock,
                                    allowedKey: key, binding: binding, now: now))
        let malformed: [String: Any] = ["id": request.uuidString, "lock": lock.uuidString, "nonce": "AA=="]
        let data = try JSONSerialization.data(withJSONObject: malformed)
        let challenge = try JSONDecoder().decode(TouchChallenge.self, from: data)
        XCTAssertNil(challenge.payload(controller: controller, receiver: receiver, binding: binding))
    }

    func testInvalidSignatureBurnsTicketEvenBeforeDeadline() throws {
        let original = ticket()
        let valid = try proof(original.challenge)
        var tampered = valid
        tampered[0] ^= 1
        let wrongSigner = P256.Signing.PrivateKey()
        let payload = try XCTUnwrap(original.challenge.payload(controller: controller, receiver: receiver, binding: binding))
        for invalid in [tampered, Data(valid.dropLast()), try wrongSigner.signature(for: payload).rawRepresentation] {
            var pending = original
            XCTAssertFalse(pending.consume(id: request, signature: invalid, lock: lock, allowedKey: key,
                                           binding: binding, now: now))
            XCTAssertFalse(pending.consume(id: request, signature: valid, lock: lock, allowedKey: key,
                                           binding: binding, now: now))
        }
    }

    func testReconnectRelockUnlockAndRevocationInvalidateProof() throws {
        let original = ticket()
        let signature = try proof(original.challenge)
        let changes: [(UUID, UUID?, Data?, Data)] = [
            (UUID(), lock, key, binding),
            (request, UUID(), key, binding),
            (request, nil, key, binding),
            (request, lock, nil, binding),
            (request, lock, P256.Signing.PrivateKey().publicKey.x963Representation, binding),
            (request, lock, key, Data(repeating: 0x55, count: 32))
        ]
        for (id, currentLock, approved, currentBinding) in changes {
            var pending = original
            XCTAssertFalse(pending.consume(id: id, signature: signature, lock: currentLock,
                                           allowedKey: approved, binding: currentBinding, now: now))
        }
    }

    func testUnlockWhileWaitingForTouchIDRejectsLateResponseAndRetry() throws {
        var pending = ticket()
        let signature = try proof(pending.challenge)
        // The challenge was issued while locked. By the time the proof arrives,
        // the console has unlocked. Even restoring the old inputs cannot retry it.
        for currentLock: UUID? in [nil, UUID(), lock] {
            XCTAssertFalse(pending.consume(id: request, signature: signature, lock: currentLock,
                                           allowedKey: key, binding: binding, now: now + .milliseconds(20)))
        }
    }

    func testGrantAndWaitingAreNotSystemUnlockReceipts() throws {
        let decisions: [AccessReply] = [.approved, .declined, .unavailable, .busy, .expired, .cancelled]
        for decision in decisions {
            XCTAssertFalse(decision.message.isEmpty)
            XCTAssertFalse(decision.message.contains("已解锁"))
            let reply = LinkMessage.touch(.accessReply(id: request, decision: decision))
            var buffer = LinkBuffer()
            XCTAssertEqual(try buffer.receive(LinkBuffer.encode(reply)), [reply])
        }
        let cases: [TouchOutcome] = [
            .notLocked, .denied, .noAccessibility, .credentialUnavailable, .targetNotReady,
            .submitFailed, .unlockFailed, .stale, .unavailable, .busy,
            .awaitingUnlock, .unlocked, .cancelled, .expired
        ]
        for outcome in cases {
            XCTAssertFalse(outcome.message.isEmpty)
            XCTAssertEqual(outcome.message.contains("已自动解锁"), outcome == .unlocked)
            let receipt = LinkMessage.touch(.result(id: request, outcome: outcome))
            var buffer = LinkBuffer()
            XCTAssertEqual(try buffer.receive(LinkBuffer.encode(receipt)), [receipt])
        }
        for old in ["checkedCandidate", "checkedNotEmpty", "checkedNoSubmit"] {
            XCTAssertThrowsError(try JSONDecoder().decode(TouchOutcome.self, from: JSONEncoder().encode(old)))
        }
    }

    func testWireFormatContainsOnlyPublicMaterialAndRequestState() throws {
        let challenge = ticket().challenge
        let signature = try proof(challenge)
        let id = request.uuidString
        let cases: [(TouchMessage, String, [String: Any])] = [
            (.offer(key: key), "offer", ["key": key.base64EncodedString()]),
            (.permission(enabled: true), "permission", ["enabled": true]),
            (.requestAccess(request), "requestAccess", ["_0": id]),
            (.withdrawAccess(request), "withdrawAccess", ["_0": id]),
            (.accessReply(id: request, decision: .approved), "accessReply", ["id": id, "decision": "approved"]),
            (.endGrant, "endGrant", [:]),
            (.begin(request), "begin", ["_0": id]),
            (.challenge(challenge), "challenge", ["_0": ["id": id, "lock": lock.uuidString,
                                                        "nonce": challenge.nonce.base64EncodedString()]]),
            (.proof(id: request, signature: signature), "proof", ["id": id, "signature": signature.base64EncodedString()]),
            (.cancel(request), "cancel", ["_0": id]),
            (.result(id: request, outcome: .awaitingUnlock), "result", ["id": id, "outcome": "awaitingUnlock"]),
            (.result(id: request, outcome: .unlocked), "result", ["id": id, "outcome": "unlocked"])
        ]
        var buffer = LinkBuffer()
        for (message, tag, fields) in cases {
            let bytes = try LinkBuffer.encode(.touch(message))
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
            // Exact allowlist. No secret, local keychain reference, TLS binding,
            // free-form error text, or user-input command belongs on this wire.
            let expected: NSDictionary = ["touch": ["_0": [tag: fields]]]
            XCTAssertEqual(object, expected)
            XCTAssertEqual(try buffer.receive(bytes), [.touch(message)])
        }
        XCTAssertEqual(try buffer.receive(LinkBuffer.encode(.touch(.offer(key: nil)))), [.touch(.offer(key: nil))])
    }

    func testOldPairingDoesNotGrantTouchPermissionAndRevocationKeepsPairing() throws {
        let transportKey = P256.Signing.PrivateKey().publicKey.x963Representation
        let paired = Neighbor(name: "Mac mini", publicKey: transportKey)
        let old: [String: Any] = [
            "id": paired.id.uuidString, "name": paired.name, "publicKey": transportKey.base64EncodedString(),
            "allowsWake": true, "screenIDs": [String](),
            "approvedTouchKey": key.base64EncodedString(), "credentialID": UUID().uuidString,
            "touchOnWake": true, "confirmUnlockOnWake": true,
            "touchGrant": ["key": key.base64EncodedString(), "grantedAt": 12345]
        ]
        var device = try JSONDecoder().decode(Neighbor.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertTrue(device.isValid)
        XCTAssertTrue(device.allowsWake)
        XCTAssertNil(device.touchGrant)
        XCTAssertNil(device.touchOnWake)
        let credentialID = UUID()
        device.touchGrant = TouchGrant(key: key, credentialID: credentialID,
                                       grantedAt: Date(timeIntervalSinceReferenceDate: 12345))
        XCTAssertNil(device.touchOnWake)
        device.touchOnWake = true
        let encoded = try JSONEncoder().encode(device)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNil(fields["approvedTouchKey"])
        XCTAssertNil(fields["credentialID"])
        XCTAssertNil(fields["touchOnWake"])
        XCTAssertNil(fields["confirmUnlockOnWake"])
        XCTAssertNil(fields["touchGrant"])
        XCTAssertEqual(fields["unlockOnWake"] as? Bool, true)
        let restored = try JSONDecoder().decode(Neighbor.self, from: encoded)
        XCTAssertEqual(restored, device)
        XCTAssertEqual(restored.publicKey, transportKey)
        XCTAssertEqual(restored.touchGrant?.key, key)
        XCTAssertEqual(restored.touchGrant?.credentialID, credentialID)
        device.touchOnWake = nil
        device.touchGrant = nil
        XCTAssertEqual(device, paired)
    }
}
