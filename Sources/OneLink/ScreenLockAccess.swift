import AppKit
import LinkCore
import OSLog

/// The local grant belongs to the paired public key. A peer's advertised
/// grant is only a UI hint, and only survives the current authenticated link.
@MainActor
final class ScreenLockAccess {
    private struct Peer {
        let binding: Data
        var exchange = ScreenLockExchange()
        var began = ContinuousClock.now
    }

    private unowned let app: OneLink
    private var peers: [UUID: Peer] = [:]
    private var observing = false
    private var lastAction: ContinuousClock.Instant?
    var requesting: Bool { peers.values.contains { $0.exchange.pendingID != nil } }

    init(_ app: OneLink) { self.app = app }

    func connected(_ device: Neighbor, binding: Data) {
        guard binding.count == 32,
              let current = app.devices.first(where: { $0.publicKey == device.publicKey }) else { return }
        if peers[device.id] != nil { disconnected(device.id) }
        peers[device.id] = Peer(binding: binding)
        send(.permission(allowed: current.allowsLock), to: current.id)
        events.notice("Screen lock connected, local consent=\(current.allowsLock), accessibility=\(LocalScreenLock.hasAccessibility)")
    }

    func disconnected(_ id: UUID) {
        if peers[id]?.exchange.pendingID != nil { complete(id, .unconfirmed) }
        peers[id] = nil
    }

    func sessionChanged() {
        for id in Array(peers.keys) {
            peers[id]?.exchange.revokeTicket()
            if peers[id]?.exchange.pendingID != nil { complete(id, .unconfirmed) }
        }
    }

    func togglePermission(_ device: Neighbor) {
        guard Panel.sessionAvailable, !app.occupied,
              let index = app.devices.firstIndex(where: { $0.id == device.id && $0.publicKey == device.publicKey }),
              app.devices[index].allowsLock == device.allowsLock else { return }
        let id = device.id
        app.devices[index].allowsLock.toggle()
        let current = app.devices[index]
        Store.neighbors = app.devices
        peers[id]?.exchange.revokeTicket()
        send(.permission(allowed: current.allowsLock), to: id)
        let name = app.displayName(for: current)
        events.notice("Screen lock local consent changed=\(current.allowsLock), accessibility=\(LocalScreenLock.hasAccessibility)")
        if current.allowsLock && !LocalScreenLock.hasAccessibility {
            app.notices.show("已允许「\(name)」锁定本机。还需为唤邻开启辅助功能。", menuTitle: "需开启辅助功能")
            explainIfNeeded(for: current)
        } else {
            let message = current.allowsLock ? "已允许「\(name)」锁定本机。" : "已禁止「\(name)」锁定本机。"
            app.notices.show(message, kind: .success, menuTitle: current.allowsLock ? "已允许锁定" : "已关闭锁定权限")
        }
        app.updateIcon()
    }

    func explainIfNeeded(for device: Neighbor) {
        guard !LocalScreenLock.hasAccessibility, Panel.sessionAvailable, !app.occupied,
              app.devices.contains(where: { $0.publicKey == device.publicKey && $0.allowsLock }) else { return }
        app.occupied = true
        defer { app.occupied = false }
        let alert = AppIdentity.makeAlert()
        alert.messageText = "允许唤邻操作系统的“锁屏”菜单项"
        alert.informativeText = "「\(app.displayName(for: device))」请求锁定时，唤邻会在这台 Mac 的苹果菜单中选择“锁屏”。锁定不需要登录密码，也不会授予解锁权限。\n\n在“隐私与安全性 → 辅助功能”中打开“唤邻”，即可使用。可随时在设备菜单关闭“允许对方锁定本机”。"
        alert.addButton(withTitle: "打开辅助功能设置")
        alert.addButton(withTitle: "稍后")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { LockScreenUnlocker.openAccessibilitySettings() }
    }

    private func send(_ message: ScreenLockMessage, to peer: UUID) {
        guard let binding = peers[peer]?.binding else { return }
        app.sendScreenLock(message, peer: peer, binding: binding)
    }

    func guidance(for device: Neighbor) -> String? {
        guard app.isConnected(device) else { return "请确认两台 Mac 在同一局域网、都已打开唤邻，等加密直连后再试。" }
        guard let peer = peers[device.id] else { return "请将两台 Mac 的唤邻都更新到支持“立即锁定”的版本。原配对可继续使用。" }
        guard let allowed = peer.exchange.peerAllowsLock else { return "正在确认对方的锁定权限，请稍后再试。" }
        return allowed ? nil : "在「\(app.displayName(for: device))」打开唤邻主界面，点这台 Mac 旁的“…” → “允许对方锁定本机”。按提示开启辅助功能即可，无需重新配对或输入密码。"
    }

    func canRequest(_ device: Neighbor) -> Bool {
        !app.occupied && !app.touch.prompting && !observing && app.canWake(device)
    }

    func request(_ device: Neighbor) {
        let peer = device.id
        guard Panel.sessionAvailable, canRequest(device),
              app.devices.contains(where: { $0.id == peer && $0.publicKey == device.publicKey }) else { return }
        if let help = guidance(for: device) {
            app.alert("如何锁定「\(app.displayName(for: device))」？", help)
            return
        }
        guard let id = peers[peer]?.exchange.begin() else { return }
        peers[peer]?.began = .now
        app.touch.clearConfirmation(peer)
        app.busy.insert(peer)
        app.suppressEdgeWake(for: peer)
        app.latest[peer] = "正在锁定…"
        app.notices.clear()
        app.updateIcon()
        send(.request(id: id), to: peer)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.peers[peer]?.exchange.pendingID == id else { return }
            self.complete(peer, .unconfirmed)
        }
    }

    func receive(_ message: ScreenLockMessage, from device: Neighbor, binding: Data) {
        let peer = device.id
        guard peers[peer]?.binding == binding,
              let current = app.devices.first(where: { $0.id == peer && $0.publicKey == device.publicKey }) else { return }
        switch message {
        case .permission(let allowed):
            if !allowed, peers[peer]?.exchange.pendingID != nil { complete(peer, .denied) }
            peers[peer]?.exchange.receivedPermission(allowed)
            events.notice("Screen lock peer consent=\(allowed)")
            app.updateIcon()
        case .request(let id):
            handleRequest(id, token: nil, from: current, binding: binding)
        case .confirm(let id, let token):
            handleRequest(id, token: token, from: current, binding: binding)
        case .challenge(let id, let token):
            guard Panel.sessionAvailable, !app.touch.prompting, !app.occupied,
                  peers[peer]?.exchange.confirm(id: id) == true else { return }
            send(.confirm(id: id, token: token), to: peer)
        case .result(let id, let outcome):
            guard peers[peer]?.exchange.finish(id: id, outcome: outcome) == true else { return }
            complete(peer, outcome)
        }
    }

    private func handleRequest(_ id: UUID, token: UUID?, from device: Neighbor, binding: Data) {
        let peer = device.id
        func reply(_ outcome: ScreenLockOutcome) {
            // A rejected confirmation must not become valid later if the local
            // user closes a dialog or grants Accessibility within its lifetime.
            if token != nil { peers[peer]?.exchange.revokeTicket(matching: id) }
            send(.result(id: id, outcome: outcome), to: peer)
        }
        guard device.allowsLock else { reply(.denied); return }
        let session: UInt64
        switch LocalScreenLock.check() {
        case .failure(let refusal): reply(refusal.outcome); return
        case .success(let auditID): session = auditID
        }
        guard !observing, !app.occupied, !app.touch.prompting, !app.touch.receivingUnlock,
              app.busy.isEmpty, lastAction.map({ $0 + .seconds(3) <= .now }) ?? true else {
            reply(.busy); return
        }
        guard let token else {
            guard let challenge = peers[peer]?.exchange.issue(id: id, allowed: device.allowsLock, session: session)
            else { reply(.busy); return }
            send(.challenge(id: id, token: challenge), to: peer)
            return
        }
        guard peers[peer]?.exchange.consume(id: id, token: token, allowed: device.allowsLock, session: session) == true
        else { reply(.expired); return }
        // No await between re-checking local consent, consuming the ticket and pressing.
        if let refusal = LocalScreenLock.submit(session: session) { reply(refusal); return }
        observing = true
        lastAction = .now
        Task { @MainActor [weak self] in
            let outcome = await LocalScreenLock.observe(session: session)
            guard let self else { return }
            self.observing = false
            events.notice("Screen lock receiver outcome=\(outcome.rawValue, privacy: .public)")
            guard self.peers[peer]?.binding == binding else { return }
            self.send(.result(id: id, outcome: outcome), to: peer)
        }
    }

    private func complete(_ peer: UUID, _ outcome: ScreenLockOutcome) {
        guard let began = peers[peer]?.began else { return }
        peers[peer]?.exchange.cancel()
        app.busy.remove(peer)
        app.suppressEdgeWake(for: peer)
        let elapsed = Int(began.duration(to: .now) / .milliseconds(1))
        events.notice("Screen lock controller outcome=\(outcome.rawValue, privacy: .public), elapsed=\(elapsed) ms")
        guard let target = app.devices.first(where: { $0.id == peer }) else { return }
        let name = app.displayName(for: target)
        let title: String
        let text: String
        switch outcome {
        case .locked: title = "已锁定"; text = "「\(name)」已锁定。"
        case .alreadyLocked: title = "已经锁定"; text = "「\(name)」已处于锁屏状态。"
        case .denied: title = "未获锁定权限"; text = "请在「\(name)」的设备菜单开启“允许对方锁定本机”。"
        case .needsAccessibility: title = "对方需开启辅助功能"; text = "请在「\(name)」的“隐私与安全性 → 辅助功能”中允许唤邻。"
        case .busy: title = "对方正忙"; text = "「\(name)」正忙，请稍后再试。"
        case .unavailable: title = "无法锁定"; text = "请检查「\(name)」的当前桌面和访达的苹果菜单中是否可用“锁屏”。"
        case .expired: title = "锁定请求已过期"; text = "请求已过期，请检查「\(name)」的状态。"
        case .unconfirmed: title = "未确认锁定"; text = "未确认「\(name)」是否锁定，请查看对方屏幕。"
        }
        let success = outcome == .locked || outcome == .alreadyLocked
        app.latest[peer] = title + " · " + Date().formatted(date: .omitted, time: .shortened)
        app.notices.show(text, kind: success ? .success : .warning, menuTitle: title, duration: success ? 6 : 20)
        app.updateIcon()
    }
}
