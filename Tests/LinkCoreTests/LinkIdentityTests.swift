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
                if isClient { clientCode = peer.code }
                else { serverCode = peer.code }
                if let clientCode, let serverCode {
                    XCTAssertEqual(clientCode, serverCode)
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
}
