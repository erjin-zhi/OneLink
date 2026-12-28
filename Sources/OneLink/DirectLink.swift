import AppKit
import LinkCore
import Network

/// One bounded, ordered TLS stream. All callbacks and state transitions use the main queue.
@MainActor
private final class Channel {
    let transport: NWConnection
    let target: NearbyMac?
    let initiatingPair: Bool
    var peer: Neighbor?
    var code: String?
    var approval: PairApproval?
    var authenticated = false
    var binding: Data?
    var supportsLock = false
    var serving = false
    var lastRead = ContinuousClock.now - .seconds(1)
    private var buffer = LinkBuffer()
    private var deadline: Task<Void, Never>?
    private weak var owner: DirectLink?
    private(set) var closed = false

    init(_ transport: NWConnection, owner: DirectLink, target: NearbyMac?, pairing: Bool) {
        self.transport = transport
        self.owner = owner
        self.target = target
        initiatingPair = pairing
    }

    func start() {
        expire(after: 10)
        transport.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, !self.closed else { return }
                switch state {
                case .ready:
                    guard let proof = LinkIdentity.peer(on: self.transport) else { self.close(); return }
                    self.peer = Neighbor(name: self.target?.name ?? "Mac", publicKey: proof.key)
                    self.code = proof.code
                    if let target = self.target {
                        guard self.peer?.id == target.id, let owner = self.owner else { self.close(); return }
                        self.send(.hello(name: owner.discovery.name, pairing: self.initiatingPair, supportsLock: true))
                    }
                    self.receive()
                case .waiting(.tls): self.close()
                case .failed(let error):
                    events.error("Direct connection failed: \(String(describing: error), privacy: .public)")
                    self.close()
                case .cancelled: self.close()
                default: break
                }
            }
        }
        transport.viabilityUpdateHandler = { [weak self] viable in
            MainActor.assumeIsolated {
                if !viable, self?.authenticated == true { self?.close() }
            }
        }
        transport.start(queue: .main)
    }

    func expire(after seconds: Int?) {
        deadline?.cancel()
        guard let seconds else { deadline = nil; return }
        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.close() }
        }
    }

    private func receive() {
        transport.receive(minimumIncompleteLength: 1, maximumLength: LinkBuffer.limit) { [weak self] data, _, eof, error in
            MainActor.assumeIsolated {
                guard let self, !self.closed else { return }
                do {
                    if let data {
                        for message in try self.buffer.receive(data) where !self.closed {
                            self.owner?.handle(message, on: self)
                        }
                    }
                } catch { self.close(); return }
                if eof || error != nil { self.close() }
                if !self.closed { self.receive() }
            }
        }
    }

    func send(_ message: LinkMessage) {
        guard !closed, let data = try? LinkBuffer.encode(message) else { close(); return }
        transport.send(content: data, completion: .contentProcessed { [weak self] error in
            MainActor.assumeIsolated {
                if error != nil { self?.close() }
            }
        })
    }

    func close(notifyRevocation: Bool = false) {
        guard !closed else { return }
        closed = true
        deadline?.cancel()
        if notifyRevocation, let data = try? LinkBuffer.encode(.forgotten) {
            let connection = transport
            connection.send(content: data, completion: .contentProcessed { _ in connection.cancel() })
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { connection.cancel() }
        } else { transport.cancel() }
        owner?.lost(self)
    }
}

@MainActor
final class DirectLink {
    private unowned let app: OneLink
    fileprivate let discovery: Discovery
    private var channels = [ObjectIdentifier: Channel]()
    private var online = [UUID: Channel]()
    private var pending: Channel?
    private var panel: PairPanel?
    private var retry: Timer?
    private var lastPrompt = ContinuousClock.now - .seconds(10)
    private var lastWake: [UUID: ContinuousClock.Instant] = [:]
    private var nextDial: [UUID: ContinuousClock.Instant] = [:]
    private var requests: [UUID: (channel: Channel, wake: Bool, result: CheckedContinuation<Observation, Error>)] = [:]
    private var stopped = false

    init(_ app: OneLink, identity: LinkIdentity) {
        self.app = app
        discovery = Discovery(identity: identity)
    }

    var deviceID: UUID { discovery.identity.id }

    func sendTouch(_ message: TouchMessage, peer: UUID, binding: Data) {
        guard let channel = online[peer], channel.binding == binding, isLive(channel) else { return }
        channel.send(.touch(message))
    }

    func sendScreenLock(_ message: ScreenLockMessage, peer: UUID, binding: Data) {
        guard let channel = online[peer], channel.supportsLock, channel.binding == binding,
              isLive(channel) else { return }
        channel.send(.screenLock(message))
    }

    func start() {
        discovery.onChange = { [weak self] peers in
            guard let self else { return }
            self.app.nearby = peers
            self.reconnect()
            self.app.updateIcon()
            events.notice("Bonjour nearby: \(peers.count)")
        }
        discovery.onIssue = { [weak self] message in
            self?.app.networkIssue = message
            self?.app.updateIcon()
        }
        discovery.onAccept = { [weak self] connection in
            guard let self, !self.stopped, self.channels.count - self.online.count < 8 else {
                connection.cancel(); return
            }
            self.open(connection, target: nil, pairing: false)
        }
        discovery.start()
        retry = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.reconnect() }
        }
    }

    func stop() {
        stopped = true
        retry?.invalidate()
        discovery.stop()
        for channel in Array(channels.values) { channel.close() }
    }

    var pairing: Bool { pending != nil }
    func connected(_ id: UUID) -> Bool { online[id] != nil }

    private func open(_ connection: NWConnection, target: NearbyMac?, pairing: Bool) {
        let stream = Channel(connection, owner: self, target: target, pairing: pairing)
        channels[ObjectIdentifier(stream)] = stream
        if pairing { pending = stream }
        stream.start()
    }

    private func dial(_ mac: NearbyMac, pairing: Bool) {
        let options = discovery.identity.parameters(expectedID: mac.id)
        open(NWConnection(to: mac.endpoint, using: options), target: mac, pairing: pairing)
    }

    func reconnect() {
        guard !stopped else { return }
        for device in app.devices where !connected(device.id) {
            guard let mac = app.nearby.first(where: { $0.id == device.id }),
                  !channels.values.contains(where: { $0.target?.id == device.id || $0.peer?.id == device.id }) else { continue }
            // Let the lower ID dial first, but allow the other direction on asymmetric networks.
            if nextDial[device.id] == nil, discovery.identity.id.uuidString > device.id.uuidString {
                nextDial[device.id] = .now + .seconds(2)
            }
            if let after = nextDial[device.id], after > .now { continue }
            nextDial[device.id] = .now + .seconds(5)
            dial(mac, pairing: false)
        }
    }

    func pair(_ mac: NearbyMac) {
        guard pending == nil else { panel?.present(); return }
        guard !app.devices.contains(where: { $0.id == mac.id }), Panel.sessionAvailable else { return }
        app.notices.clear()
        dial(mac, pairing: true)
    }

    func cancelPairing() { pending?.close() }

    private func prompt(_ channel: Channel, peer: Neighbor) {
        let incoming = channel.target == nil
        guard let code = channel.code, Panel.sessionAvailable, !app.occupied,
              incoming ? (pending == nil && app.canReceivePairing && lastPrompt + .seconds(4) <= .now) : pending === channel
        else { channel.close(); return }
        if incoming { lastPrompt = .now }
        pending = channel
        channel.approval = PairApproval()
        channel.expire(after: 120)
        panel = PairPanel(name: peer.name, code: code, incoming: incoming,
                          supportsLock: channel.supportsLock) { [weak self, weak channel] accept in
            guard let self, let channel, self.pending === channel else { return }
            guard accept, Panel.sessionAvailable else { channel.close(); return }
            channel.peer?.allowsLock = channel.supportsLock && self.panel?.allowsLock == true
            channel.approval?.acceptLocal()
            channel.send(.confirm)
            self.tryCommit(channel)
        }
        panel?.present()
        events.notice("Pairing awaiting approval on both screens")
    }

    private func tryCommit(_ channel: Channel) {
        guard pending === channel, channel.approval?.complete == true, let peer = channel.peer else { return }
        guard Panel.sessionAvailable, !app.devices.contains(where: { $0.id == peer.id }) else {
            channel.close(); return
        }
        pending = nil
        panel?.dismiss()
        panel = nil
        app.devices.append(peer)
        Store.neighbors = app.devices
        events.notice("Pairing completed after mutual confirmation")
        activate(channel, peer)
        app.resume()
        if peer.allowsLock { app.screenLock.explainIfNeeded(for: peer) }
    }

    private func activate(_ channel: Channel, _ device: Neighbor) {
        if let other = online[device.id] {
            // On simultaneous reconnects both machines keep the same stream.
            let localFirst = discovery.identity.id.uuidString < device.id.uuidString
            guard (channel.target != nil) == localFirst, (other.target != nil) != localFirst else {
                channel.close(); return
            }
            other.close()
        }
        channel.expire(after: nil)
        channel.code = nil
        channel.approval = nil
        channel.authenticated = true
        online[device.id] = channel
        nextDial[device.id] = nil
        app.updateIcon()
        events.notice("Direct peer connected via mutual TLS")
        announce(to: channel)
        if let binding = LinkIdentity.authorizationBinding(on: channel.transport) {
            channel.binding = binding
            app.touch.connected(device.id, binding: binding)
            if channel.supportsLock { app.screenLock.connected(device, binding: binding) }
        }
    }

    fileprivate func handle(_ message: LinkMessage, on channel: Channel) {
        guard let remote = channel.peer else { channel.close(); return }
        let stored = app.devices.first { $0.id == remote.id && $0.publicKey == remote.publicKey }
        if !channel.authenticated {
            switch message {
            case let .hello(name, pairing, supportsLock) where channel.approval == nil:
                guard channel.target == nil || channel.initiatingPair == pairing else { channel.close(); return }
                if !pairing && stored == nil { channel.close(notifyRevocation: true); return }
                channel.supportsLock = supportsLock == true
                if channel.target == nil {
                    channel.send(.hello(name: discovery.name, pairing: pairing, supportsLock: true))
                }
                if pairing {
                    guard stored == nil else { channel.close(); return }
                    let candidate = Neighbor(name: name, publicKey: remote.publicKey)
                    channel.peer = candidate
                    prompt(channel, peer: candidate)
                } else if let stored { activate(channel, stored) }
            case .confirm where pending === channel && channel.approval != nil:
                channel.approval?.acceptRemote()
                tryCommit(channel)
            case .forgotten where stored != nil:
                forget(remote.id, notify: false)
            default: channel.close()
            }
            return
        }
        guard let device = stored, online[remote.id] === channel else { channel.close(); return }
        switch message {
        case .screenLock(let message):
            guard channel.supportsLock, let binding = channel.binding else { return }
            app.screenLock.receive(message, from: device, binding: binding)
        case .touch(let message):
            guard let binding = channel.binding else { return }
            app.touch.receive(message, from: device, binding: binding)
        case .forgotten: forget(device.id, notify: false)
        case .screens(let reading):
            guard reading.state == .awake || reading.state == .asleep else { channel.close(); return }
            app.receivedStatus(device, reading)
        case let .request(id, wake): serve(id, wake: wake, device: device, on: channel)
        case let .reply(id, reading):
            guard let request = requests[id], request.channel === channel,
                  request.wake ? reading.state != .asleep : [.awake, .asleep].contains(reading.state)
            else { channel.close(); return }
            requests.removeValue(forKey: id)?.result.resume(returning: reading)
        case let .failure(id, reason):
            guard requests[id]?.channel === channel else { channel.close(); return }
            requests.removeValue(forKey: id)?.result.resume(throwing: Problem(reason.message))
        default: channel.close()
        }
    }

    func announce() { for channel in online.values { announce(to: channel) } }

    private func announce(to channel: Channel) {
        Task { [weak self, weak channel] in
            guard let channel, self?.isLive(channel) == true,
                  let observation = try? await LocalDisplay.observe(wake: false),
                  self?.isLive(channel) == true else { return }
            channel.send(.screens(observation))
        }
    }

    private func isLive(_ channel: Channel) -> Bool {
        guard let peer = channel.peer else { return false }
        return online[peer.id] === channel && app.devices.contains { $0.publicKey == peer.publicKey }
    }

    private func serve(_ id: UUID, wake: Bool, device: Neighbor, on channel: Channel) {
        guard !wake || device.allowsWake else { channel.send(.failure(id: id, reason: .denied)); return }
        guard !channel.serving, channel.lastRead + .milliseconds(150) <= .now,
              !wake || lastWake[device.id].map({ $0 + .seconds(1) <= .now }) ?? true else {
            channel.send(.failure(id: id, reason: .busy)); return
        }
        channel.serving = true
        channel.lastRead = .now
        if wake { lastWake[device.id] = .now }
        Task { [weak self, weak channel] in
            guard let self, let channel, self.isLive(channel) else { return }
            defer { channel.serving = false }
            guard !wake || self.app.devices.contains(where: { $0.id == device.id && $0.allowsWake }) else {
                channel.send(.failure(id: id, reason: .denied)); return
            }
            do {
                let reading = try await LocalDisplay.observe(wake: wake)
                if self.isLive(channel) { channel.send(.reply(id: id, reading: reading)) }
            } catch {
                events.error("Local display request failed: \(error.localizedDescription, privacy: .public)")
                channel.send(.failure(id: id, reason: .unavailable))
            }
        }
    }

    func request(_ device: Neighbor, wake: Bool, valid: () -> Bool) async throws -> (Observation, Data?) {
        if online[device.id] == nil {
            nextDial[device.id] = .now
            let deadline = ContinuousClock.now + .seconds(6)
            while online[device.id] == nil && ContinuousClock.now < deadline {
                guard valid() else { throw CancellationError() }
                reconnect()
                try await Task.sleep(for: .milliseconds(150))
            }
        }
        guard valid() else { throw CancellationError() }
        guard let channel = online[device.id], isLive(channel) else {
            throw Problem("对方离线，请确认两台 Mac 在同一局域网并已打开唤邻。")
        }
        let id = UUID()
        let reading: Observation = try await withCheckedThrowingContinuation { result in
            requests[id] = (channel, wake, result)
            channel.send(.request(id: id, wake: wake))
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let request = self?.requests.removeValue(forKey: id) else { return }
                request.result.resume(throwing: Problem("等待屏幕回执超时，请重新检查状态。"))
                request.channel.close()
            }
        }
        guard isLive(channel) else { throw CancellationError() }
        return (reading, channel.binding)
    }

    func forget(_ id: UUID, notify: Bool) {
        guard let index = app.devices.firstIndex(where: { $0.id == id }) else { return }
        let cleanedUp = app.touch.revoke(id)
        app.devices.remove(at: index)
        Store.neighbors = app.devices
        app.latest[id] = nil
        lastWake[id] = nil
        nextDial[id] = nil
        for channel in Array(channels.values) where channel.target?.id == id || channel.peer?.id == id {
            channel.close(notifyRevocation: notify && channel.authenticated)
        }
        app.resume()
        app.updateIcon()
        if !notify && cleanedUp { app.notices.show("对方已取消配对。如需连接，请重新配对。") }
    }

    fileprivate func lost(_ channel: Channel) {
        channels[ObjectIdentifier(channel)] = nil
        if pending === channel {
            let prompted = panel != nil
            pending = nil
            panel?.dismiss()
            panel = nil
            if !stopped {
                app.notices.show(prompted ? "配对已取消或超时。" : "配对未完成，请在另一台 Mac 打开唤邻主界面后重试。")
            }
        }
        if let id = channel.peer?.id, online[id] === channel {
            online[id] = nil
            app.screenLock.disconnected(id)
            app.touch.disconnected(id)
            nextDial[id] = .now + .seconds(1)
            app.latest[id] = nil
            for key in Array(requests.keys) where requests[key]?.channel === channel {
                requests.removeValue(forKey: key)?.result.resume(throwing: Problem("连接已断开，请再次检查屏幕状态。"))
            }
            if !stopped { app.updateIcon() }
        }
    }
}
