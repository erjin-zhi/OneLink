import CryptoKit
import Network
import XCTest
@testable import LinkCore

final class LinkIdentityTests: XCTestCase {
    func testNewIdentitySwitchesPairingStoreOnlyAfterSuccess() throws {
        let domain = "OneLink.Tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let old = LinkIdentity.generation(in: defaults)
        defaults.set(Data([1]), forKey: "directMacs.\(old)")
        XCTAssertThrowsError(try LinkIdentity.createGeneration(in: defaults) { _ in throw IdentityError.invalid })
        XCTAssertEqual(LinkIdentity.generation(in: defaults), old)
        var selected = ""
        _ = try LinkIdentity.createGeneration(in: defaults) { next in
            selected = next
            XCTAssertEqual(LinkIdentity.generation(in: defaults), old)
            return try LinkIdentity(key: LinkIdentity.generate())
        }
        XCTAssertEqual(LinkIdentity.generation(in: defaults), selected)
        XCTAssertNotEqual(selected, old)
        XCTAssertNil(defaults.data(forKey: "directMacs.\(selected)"))
        XCTAssertEqual(defaults.data(forKey: "directMacs.\(old)"), Data([1]))
    }

    func testMutualTLSBindsBothIdentitiesAndPairingCode() throws {
        let exchange = try Loopback(wrongServerID: false)
        defer { exchange.stop() }
        exchange.start()
        wait(for: [exchange.completed], timeout: 10)
    }

    func testGrantProofSystemReceiptAndRevocationOverMutualTLS() throws {
        let exchange = try Loopback(wrongServerID: false)
        defer { exchange.stop() }
        exchange.start()
        wait(for: [exchange.completed], timeout: 10)
        try exchange.exerciseAuthorization()
    }

    func testWakeRequestsAndResponsesOverMutualTLS() throws {
        let exchange = try Loopback(wrongServerID: false)
        defer { exchange.stop() }
        exchange.start()
        wait(for: [exchange.completed], timeout: 10)

        let displayID = UUID().uuidString
        for wake in [false, true] {
            let id = UUID()
            let request = try exchange.relay(.request(id: id, wake: wake))
            guard case let .request(requestID, shouldWake) = request else { return XCTFail("Missing request") }
            let reading = try XCTUnwrap(Observation(reading: [.init(id: displayID, asleep: !shouldWake)],
                                                    afterWake: shouldWake))
            let reply = try exchange.relay(.reply(id: requestID, reading: reading), reply: true)
            XCTAssertEqual(reply, .reply(id: id, reading: reading))
            XCTAssertEqual(reading.state, wake ? .woken : .asleep)
        }
        let deniedID = UUID()
        _ = try exchange.relay(.request(id: deniedID, wake: true))
        let denial = try exchange.relay(.failure(id: deniedID, reason: .denied), reply: true)
        XCTAssertEqual(denial, .failure(id: deniedID, reason: .denied))
    }

    func testSingleLockRoundTripAndRevocationOverMutualTLS() throws {
        let exchange = try Loopback(wrongServerID: false)
        defer { exchange.stop() }
        exchange.start()
        wait(for: [exchange.completed], timeout: 10)

        var sender = ScreenLockExchange()
        var receiver = ScreenLockExchange()
        for allowed in [true, false] {
            let permission = try exchange.relay(.screenLock(.permission(allowed: allowed)), reply: true)
            guard case .screenLock(.permission(let enabled)) = permission else { return XCTFail("No permission") }
            sender.receivedPermission(enabled)
            if !allowed {
                XCTAssertNil(sender.begin())
                break
            }
            let id = try XCTUnwrap(sender.begin())
            let request = try exchange.relay(.screenLock(.request(id: id)))
            guard case .screenLock(.request(let incoming)) = request else { return XCTFail("No lock request") }
            let token = try XCTUnwrap(receiver.issue(id: incoming, allowed: allowed, session: 9))
            let challenge = try exchange.relay(.screenLock(.challenge(id: incoming, token: token)), reply: true)
            guard case .screenLock(.challenge(let original, let nonce)) = challenge,
                  sender.confirm(id: original) else { return XCTFail("No matching challenge") }
            let answer = try exchange.relay(.screenLock(.confirm(id: original, token: nonce)))
            guard case .screenLock(.confirm(let confirmed, let proof)) = answer,
                  receiver.consume(id: confirmed, token: proof, allowed: allowed, session: 9)
            else { return XCTFail("Invalid confirmation") }
            let receipt = try exchange.relay(.screenLock(.result(id: confirmed, outcome: .locked)), reply: true)
            guard case .screenLock(.result(let final, let outcome)) = receipt else { return XCTFail("No receipt") }
            XCTAssertEqual(outcome, .locked)
            XCTAssertTrue(sender.finish(id: final, outcome: outcome))
        }
    }

    func testSavedPairingPreservesWakeRestrictionsAndLayoutAcrossVersions() throws {
        let key = P256.Signing.PrivateKey().publicKey.x963Representation
        var saved = Neighbor(name: "Mac mini", publicKey: key)
        saved.allowsWake = false
        saved.manualEdge = .right
        saved.screenIDs = [UUID().uuidString]
        saved.peerID = UUID().uuidString
        let encoded = try JSONEncoder().encode(saved)
        var record = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        record["obsoleteOption"] = true
        let restored = try JSONDecoder().decode(Neighbor.self, from: JSONSerialization.data(withJSONObject: record))
        XCTAssertTrue(restored.isValid)
        XCTAssertEqual(restored, saved)
        let updated = try JSONSerialization.jsonObject(with: JSONEncoder().encode(restored)) as? [String: Any]
        XCTAssertNil(updated?["obsoleteOption"])
    }

    func testUnexpectedServerIdentityFailsTLS() throws {
        let exchange = try Loopback(wrongServerID: true)
        defer { exchange.stop() }
        exchange.start()
        wait(for: [exchange.completed], timeout: 10)
    }

    func testNeighborValidatesSavedIdentityAndCleansDisplayName() throws {
        let key = P256.Signing.PrivateKey().publicKey.x963Representation
        let mac = Neighbor(name: "  客厅\u{202E} Mac\nmini\u{0000}  ", publicKey: key)
        XCTAssertEqual(mac.name, "客厅 Macmini")
        XCTAssertEqual(Neighbor.displayName(" \t\n\u{2067}"), "Mac")
        XCTAssertEqual(Neighbor.displayName(String(repeating: "邻", count: 50)).count, 48)
        XCTAssertTrue(mac.isValid)
        XCTAssertFalse(Neighbor(name: "Mac", publicKey: Data()).isValid)

        let encoded = try JSONEncoder().encode(mac)
        var record = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        record["id"] = UUID().uuidString
        let changed = try JSONSerialization.data(withJSONObject: record)
        XCTAssertFalse(try JSONDecoder().decode(Neighbor.self, from: changed).isValid)
    }
}

// All callbacks run on one serial queue. Only ephemeral identities and loopback
// sockets are used, with no Bonjour registration or access to saved pairings.
private final class Loopback {
    let completed = XCTestExpectation(description: "TLS handshake result")
    private let queue = DispatchQueue(label: "OneLinkTests.loopback")
    private let server: LinkIdentity
    private let client: LinkIdentity
    private let listener: NWListener
    private let wrongServerID: Bool
    private var outgoing: NWConnection?
    private var incoming: NWConnection?
    private var serverCode: String?
    private var clientCode: String?
    private var clientBinding: Data?
    private var serverBinding: Data?
    private var received: LinkMessage?
    private var finished = false

    init(wrongServerID: Bool) throws {
        self.wrongServerID = wrongServerID
        server = try LinkIdentity(key: LinkIdentity.generate())
        client = try LinkIdentity(key: LinkIdentity.generate())
        let parameters = server.parameters(expectedID: client.id)
        parameters.requiredInterfaceType = .loopback
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() {
        listener.newConnectionHandler = { [weak self] connection in
            guard let self, incoming == nil, !finished else { connection.cancel(); return }
            incoming = connection
            observe(connection, isClient: false)
        }
        listener.stateUpdateHandler = { [weak self] state in
            guard let self, !finished else { return }
            switch state {
            case .ready where outgoing == nil:
                guard let port = listener.port else { return finish("Missing loopback port") }
                let parameters = client.parameters(expectedID: wrongServerID ? UUID() : server.id)
                parameters.requiredInterfaceType = .loopback
                let connection = NWConnection(host: .ipv4(.loopback), port: port, using: parameters)
                outgoing = connection
                observe(connection, isClient: true)
            case .failed(let error): finish("Listener failed: \(error)")
            default: break
            }
        }
        listener.start(queue: queue)
    }

    private func observe(_ connection: NWConnection, isClient: Bool) {
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection, !finished else { return }
            switch state {
            case .ready:
                guard !wrongServerID else { return finish("Accepted an unexpected server") }
                guard let peer = LinkIdentity.peer(on: connection) else { return finish("Missing TLS metadata") }
                XCTAssertEqual(LinkIdentity.identifier(for: peer.key), isClient ? server.id : client.id)
                XCTAssertEqual(peer.code.utf8.count, 6)
                XCTAssertTrue(peer.code.utf8.allSatisfy { (48...57).contains($0) })
                guard let binding = LinkIdentity.authorizationBinding(on: connection), binding.count == 32 else {
                    return finish("Missing authorization channel binding")
                }
                if isClient { clientCode = peer.code; clientBinding = binding }
                else { serverCode = peer.code; serverBinding = binding }
                if let clientCode, let serverCode {
                    XCTAssertEqual(clientCode, serverCode)
                    guard clientBinding == serverBinding else { return finish("Different authorization channel bindings") }
                    finish()
                }
            case .failed(let error), .waiting(let error):
                if wrongServerID {
                    // The listener may see the peer's alert first. Require the
                    // rejecting client's own TLS error, not an arbitrary failure.
                    guard isClient else { return }
                    if case .tls = error { return finish() }
                }
                finish("Connection failed: \(error)")
            default: break
            }
        }
        connection.start(queue: queue)
    }

    private func finish(_ failure: String? = nil) {
        finished = true
        if let failure { XCTFail(failure) }
        completed.fulfill()
    }

    func stop() {
        queue.sync {
            finished = true
            incoming?.cancel()
            outgoing?.cancel()
            listener.cancel()
        }
    }
}

private extension Loopback {
    // One frame in flight at a time. Wait for all its bytes even if TCP splits
    // the frame, and use the decoded message in the next step of the exchange.
    func relay(_ message: LinkMessage, reply: Bool = false) throws -> LinkMessage {
        let bytes = try LinkBuffer.encode(message)
        let (sender, receiver) = try queue.sync {
            received = nil
            return (try XCTUnwrap(reply ? incoming : outgoing), try XCTUnwrap(reply ? outgoing : incoming))
        }
        let delivered = XCTestExpectation(description: "Receive TLS frame")
        receiver.receive(minimumIncompleteLength: bytes.count, maximumLength: bytes.count) { [weak self] data, _, _, error in
            defer { delivered.fulfill() }
            var buffer = LinkBuffer()
            guard error == nil, let data, let frames = try? buffer.receive(data), frames.count == 1 else { return }
            self?.received = frames[0]
        }
        sender.send(content: bytes, completion: .contentProcessed { error in XCTAssertNil(error) })
        XCTAssertEqual(XCTWaiter.wait(for: [delivered], timeout: 3), .completed)
        let decoded = try XCTUnwrap(queue.sync { received })
        XCTAssertEqual(decoded, message)
        return decoded
    }

    func relay(_ message: TouchMessage, reply: Bool = false) throws -> TouchMessage {
        guard case .touch(let value) = try relay(.touch(message), reply: reply) else {
            throw IdentityError.invalid
        }
        return value
    }

    func exerciseAuthorization() throws {
        let (local, remote) = try queue.sync { (try XCTUnwrap(clientBinding), try XCTUnwrap(serverBinding)) }
        let signer = P256.Signing.PrivateKey()
        let accessID = UUID(), lock = UUID()
        guard case .offer(let key?) = try relay(.offer(key: signer.publicKey.x963Representation)),
              case .requestAccess(let id) = try relay(.requestAccess(accessID)) else { return XCTFail("No offer") }
        let application = AccessApplication(peer: client.id, id: id, key: key, binding: remote)
        guard case .permission(true) = try relay(.permission(enabled: true), reply: true),
              case .accessReply(let approved, .approved) = try relay(.accessReply(id: id, decision: .approved), reply: true),
              application.matches(peer: client.id, request: approved, key: key, binding: local)
        else { return XCTFail("Unmatched approval") }

        var grant: TouchGrant? = TouchGrant(key: key, credentialID: UUID())
        var request = try XCTUnwrap(WakeIntent.manual.confirmation(after: .woken, peer: server.id, binding: local,
                                                                   authorized: grant != nil, edgeEnabled: false))
        guard case .begin(let requestID) = try relay(.begin(request.id)) else { return XCTFail("Missing request") }
        var ticket = TouchTicket(request: requestID, lock: lock, controller: client.id, receiver: server.id,
                                 key: key, binding: remote)
        guard case .challenge(let challenge) = try relay(.challenge(ticket.challenge), reply: true),
              request.matches(peer: server.id, request: challenge.id, binding: local), request.advance(to: .signing),
              let payload = challenge.payload(controller: client.id, receiver: server.id, binding: local)
        else { return XCTFail("Unexpected challenge") }
        let proof = try signer.signature(for: payload).rawRepresentation
        guard request.advance(to: .signed),
              case .proof(let proofID, let signature) = try relay(.proof(id: challenge.id, signature: proof))
        else { return XCTFail("Missing proof") }
        var other = ticket, wrongBinding = remote
        wrongBinding[0] ^= 1
        XCTAssertFalse(other.consume(id: proofID, signature: signature, lock: lock, allowedKey: grant?.key, binding: wrongBinding))
        guard ticket.consume(id: proofID, signature: signature, lock: lock, allowedKey: grant?.key, binding: remote),
              case .result(let waiting, .awaitingUnlock) = try relay(.result(id: proofID, outcome: .awaitingUnlock), reply: true),
              request.accepts(.awaitingUnlock, peer: server.id, request: waiting, binding: local, authorized: grant != nil),
              request.advance(to: .waiting)
        else { return XCTFail("Missing confirmation wait") }

        // Simulate the desktop transition for this proof, independent of the earlier grant request.
        let check = AccessApplication(peer: client.id, id: proofID, key: key, binding: remote)
        let observation = UnlockObservation(application: check, lock: lock, session: 42)
        func outcome(_ desktop: Bool) -> TouchOutcome? {
            observation.outcome(lock: lock, session: 42, key: grant?.key, binding: remote,
                                desktopConfirmed: desktop, canRetry: true)
        }
        XCTAssertNil(outcome(false))
        let resultAfterUnlock = try XCTUnwrap(outcome(true))
        let receipt = try relay(.result(id: observation.application.id, outcome: resultAfterUnlock), reply: true)
        XCTAssertEqual(receipt, .result(id: request.id, outcome: .unlocked))
        guard case .result(let resultID, let result) = receipt else { return XCTFail("Missing receipt") }
        XCTAssertTrue(request.accepts(result, peer: server.id, request: resultID, binding: local, authorized: grant != nil))
        guard case .endGrant = try relay(.endGrant) else { return XCTFail("Missing revocation") }
        grant = nil
        XCTAssertEqual(outcome(true), .stale)
        XCTAssertEqual(try relay(.permission(enabled: grant != nil), reply: true), .permission(enabled: false))
    }
}
