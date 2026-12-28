import AppKit
import CryptoKit
import LinkCore

/// No incoming message can start a local authentication prompt. Access grants
/// and one-shot unlock requests have separate identifiers and lifetimes.
@MainActor
final class TouchAccess {
    private unowned let app: OneLink
    private let signer = TouchSigner()
    private var ownKey: Data?
    private var signerProblem: String?
    private var sessions: [UUID: Data] = [:]
    private var offers: [UUID: Data] = [:]
    private var permitted = Set<UUID>()
    private var relinquishing = [UUID: UUID]()
    private var approvedApplications = [UUID: UUID]()

    private var applying: AccessApplication?
    private var reviewing: AccessApplication?
    private var received = false
    private var panel: AuthorizationPanel?
    private var formDialog: AuthorizationDialog?
    private var dialog: NSAlert?
    private var lastInvitation: [UUID: ContinuousClock.Instant] = [:]

    private(set) var lockID = UUID()
    private var ticket: (peer: UUID, session: UInt64, value: TouchTicket)?
    private var observation: UnlockObservation?
    private var waitingAnnounced = false
    private var submittingUnlock = false
    private var outbound: UnlockRequest?
    private var manualRequest = false
    private var proofSentAt: ContinuousClock.Instant?
    private var confirmations: [UUID: UUID] = [:]
    private var lastRequest: [UUID: ContinuousClock.Instant] = [:]

    init(_ app: OneLink) { self.app = app }

    var prompting: Bool { applying != nil || reviewing != nil || outbound != nil || !relinquishing.isEmpty }
    var receivingUnlock: Bool { ticket != nil || observation != nil || submittingUnlock }
    var hasTouchID: Bool { ownKey != nil }
    func hasOffer(_ id: UUID) -> Bool { offers[id] != nil }
    func canApprove(_ id: UUID) -> Bool { permitted.contains(id) && ownKey != nil && sessions[id] != nil && relinquishing[id] == nil }
    func isRequesting(_ id: UUID) -> Bool { applying?.peer == id }
    func hasIncoming(_ id: UUID) -> Bool { received && reviewing?.peer == id }
    func isActive(_ id: UUID) -> Bool { outbound?.peer == id }

    func clearConfirmation(_ id: UUID) {
        confirmations[id] = nil
    }

    func status(_ id: UUID) -> String? {
        if relinquishing[id] != nil { return "等待对方确认撤销" }
        if reviewing?.peer == id { return formDialog != nil ? "正在审核申请" : "待审核解锁申请" }
        if isRequesting(id) { return "等待对方批准" }
        if let request = outbound, request.peer == id {
            switch request.phase {
            case .requested: return "正在检查锁屏"
            case .signing: return "请按指纹"
            case .signed: return "正在提交解锁"
            case .waiting: return "正在自动解锁"
            }
        }
        if confirmations[id] != nil { return "已自动解锁" }
        if let peer = device(id), peer.touchGrant != nil, !LockScreenUnlocker.hasAccessibility {
            return "需开启辅助功能"
        }
        return nil
    }

    private func send(_ message: TouchMessage, to id: UUID) {
        guard let binding = sessions[id] else { return }
        app.sendTouch(message, peer: id, binding: binding)
    }

    private func notice(_ text: String, kind: TransientNotice.Kind = .information, menuTitle: String? = nil) {
        app.notices.show(text, kind: kind, menuTitle: menuTitle, duration: kind == .success ? 6 : 20)
    }

    private func device(_ id: UUID) -> Neighbor? { app.devices.first { $0.id == id } }
    private func authorizedGrant(_ id: UUID) -> TouchGrant? {
        guard let peer = device(id), peer.allowsWake, let grant = peer.touchGrant,
              grant.key == offers[id], sessions[id] != nil else { return nil }
        return grant
    }
    private func authorizedKey(_ id: UUID) -> Data? { authorizedGrant(id)?.key }

    func connected(_ id: UUID, binding: Data) {
        guard binding.count == 32 else { return }
        if sessions[id] != nil { disconnected(id) }
        sessions[id] = binding
        if desktop { loadSigner() }
        send(.offer(key: ownKey), to: id)
        app.updateIcon()
    }

    private func loadSigner() {
        guard ownKey == nil else { return }
        do {
            ownKey = try signer.publicKey()
            signerProblem = nil
        } catch { signerProblem = error.localizedDescription }
    }

    func refreshSigner() {
        guard ownKey == nil, !sessions.isEmpty, desktop else { return }
        loadSigner()
        guard let ownKey else { return }
        for id in sessions.keys { send(.offer(key: ownKey), to: id) }
        app.updateIcon()
    }

    func disconnected(_ id: UUID) {
        clearConfirmation(id)
        sessions[id] = nil
        offers[id] = nil
        permitted.remove(id)
        approvedApplications[id] = nil
        if relinquishing.removeValue(forKey: id) != nil { notice("连接已断开，请重连后检查对方是否已撤销授权。", kind: .warning) }
        invalidateReceiver(id, reason: .stale)
        if reviewing?.peer == id { endReview(.cancelled) }
        if applying?.peer == id {
            applying = nil
            notice("与对方的连接已断开。重新连接后，请检查授权状态。", kind: .warning)
            app.updateIcon()
        }
        if outbound?.peer == id {
            finish("设备已断开，本次解锁结果未确认。")
        }
    }

    func sessionChanged() {
        lockID = UUID()
        confirmations.removeAll()
        if let id = ticket?.peer { invalidateReceiver(id, reason: .stale) }
        if let id = observation?.application.peer { invalidateReceiver(id, reason: .stale) }
        if reviewing != nil { endReview(.cancelled) }
        // Also dismiss an in-progress password change on lock or user switch.
        if let formDialog, NSApp.modalWindow === formDialog { NSApp.abortModal() }
        if let id = applying?.peer ?? outbound?.peer { cancel(id) }
    }

    /// Called only for the unlock notification. Submitting a password alone is
    /// not proof; verify console ownership, original audit session and desktop.
    func unlocked() {
        if let watch = observation { confirmDesktop(watch, attempts: 25) }
        else { sessionChanged() }
        // The foreground app may still be loginwindow at notification delivery.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.refreshSigner() }
        app.updateIcon()
    }

    private func confirmDesktop(_ watch: UnlockObservation, attempts: Int) {
        guard observation?.application == watch.application, watch.lock == lockID else { return }
        let snapshot = ConsoleState.current()
        let id = watch.application.peer
        guard let result = watch.outcome(lock: lockID, session: snapshot?.auditID, key: authorizedKey(id),
                                         binding: sessions[id], desktopConfirmed: snapshot?.desktop == true,
                                         canRetry: attempts > 0) else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.confirmDesktop(watch, attempts: attempts - 1)
            }
            return
        }
        invalidateReceiver(id, reason: result)
        sessionChanged()
        app.updateIcon()
    }

    private var desktop: Bool { ConsoleState.current()?.desktop == true }

    func updatePermission(_ peer: Neighbor) {
        let enabled = authorizedGrant(peer.id) != nil
        if !enabled { invalidateReceiver(peer.id, reason: .denied) }
        if !peer.allowsWake, reviewing?.peer == peer.id { endReview(.cancelled) }
        send(.permission(enabled: enabled), to: peer.id)
    }

    private func invalidateReceiver(_ id: UUID, reason: TouchOutcome) {
        if let pending = ticket, pending.peer == id {
            ticket = nil
            send(.result(id: pending.value.challenge.id, outcome: reason), to: id)
        }
        if let pending = observation, pending.application.peer == id {
            let sentWaiting = waitingAnnounced
            observation = nil
            waitingAnnounced = false
            if reason == .unlocked && !sentWaiting {
                send(.result(id: pending.application.id, outcome: .awaitingUnlock), to: id)
            }
            send(.result(id: pending.application.id, outcome: reason), to: id)
            events.notice("Receiver unlock observation finished: \(reason.rawValue, privacy: .public)")
            if reason == .unlocked, let name = device(id)?.name {
                notice("已通过「\(name)」的指纹自动解锁本机。", kind: .success, menuTitle: "本机已解锁")
            } else if reason == .unlockFailed {
                notice("已提交一次密码但系统未解锁，请检查本机解锁密码是否需要更新。", kind: .warning, menuTitle: "未能解锁本机…")
            }
        }
    }

    func receive(_ message: TouchMessage, from peer: Neighbor, binding: Data) {
        let id = peer.id
        guard sessions[id] == binding, let local = app.deviceID, device(id)?.publicKey == peer.publicKey else { return }
        switch message {
        case .offer(let offered):
            let key = offered.flatMap { data -> Data? in
                guard data.count == 65, (try? P256.Signing.PublicKey(x963Representation: data)) != nil else { return nil }
                return data
            }
            if offers[id] != key {
                invalidateReceiver(id, reason: .stale)
                if reviewing?.peer == id { endReview(.cancelled) }
            }
            offers[id] = key
            // A missing key may just mean the controller is locked. A different
            // signing identity never inherits an existing grant or its saved password.
            if let key, let grant = peer.touchGrant, key != grant.key {
                if revoke(id) {
                    notice("「\(peer.name)」已更换指纹密钥，已删除旧授权密码，请重新授权。", kind: .warning, menuTitle: "需要重新授权…")
                }
            } else { updatePermission(peer) }
            app.updateIcon()
        case .permission(let enabled):
            if enabled, ownKey != nil { permitted.insert(id) }
            else {
                permitted.remove(id)
                clearConfirmation(id)
                if ownKey != nil { clearAuto(id) }
                if !enabled, relinquishing.removeValue(forKey: id) != nil {
                    notice("「\(peer.name)」已确认收回解锁权限。")
                }
                if isActive(id) { finish("对方已撤销授权或暂时不可用。") }
            }
            app.updateIcon()
        case .requestAccess(let request):
            receiveApplication(request, peer: peer, binding: binding)
        case .withdrawAccess(let request):
            if reviewing?.id == request, hasIncoming(id) { endReview(.cancelled) }
            // A withdrawal can cross an approval already sent on this channel.
            // Do not revoke an unrelated grant made later or by hand.
            else if approvedApplications[id] == request, revoke(id) {
                notice("「\(peer.name)」已撤回申请，本次授权及保存的密码已移除。")
            }
        case .accessReply(let request, let decision):
            guard applying?.matches(peer: id, request: request, key: ownKey, binding: binding) == true else { return }
            applying = nil
            if decision == .approved && !canApprove(id) {
                notice("尚未收到授权状态，请检查连接。", kind: .warning)
            } else {
                switch decision {
                case .approved: notice(decision.message, kind: .success, menuTitle: "对方已授权")
                case .unavailable, .expired: notice(decision.message, kind: .warning)
                default: notice(decision.message)
                }
            }
            app.updateIcon()
        case .endGrant:
            if reviewing?.peer == id { endReview(.cancelled) }
            if peer.touchGrant != nil {
                if revoke(id) { notice("「\(peer.name)」已放弃本机授予的解锁权限。") }
            } else { updatePermission(peer) }
        case .begin(let request):
            issueTicket(request, peer: id, local: local, binding: binding)
        case .challenge(let challenge):
            sign(challenge, peer: peer, local: local, binding: binding)
        case .cancel(let request):
            if (ticket?.peer == id && ticket?.value.challenge.id == request) ||
                (observation?.application.peer == id && observation?.application.id == request) {
                invalidateReceiver(id, reason: .cancelled)
            }
        case .proof(let request, let signature):
            receiveProof(request, signature: signature, peer: id, local: local, binding: binding)
        case .result(let request, let outcome):
            guard outbound?.accepts(outcome, peer: id, request: request, binding: binding,
                                    authorized: canApprove(id)) == true else { return }
            let elapsedMs: Int = proofSentAt.map {
                let c = (ContinuousClock.now - $0).components
                return Int(c.seconds) * 1000 + Int(c.attoseconds / 1_000_000_000_000_000)
            } ?? -1
            events.notice("Controller received touch outcome=\(outcome.rawValue, privacy: .public), afterProofMs=\(elapsedMs)")
            switch outcome {
            case .awaitingUnlock:
                guard outbound?.advance(to: .waiting) == true else { return }
                notice("指纹已通过，正在自动解锁「\(peer.name)」…", menuTitle: "正在自动解锁…")
                scheduleTimeout(request, seconds: 20)
                app.updateIcon()
            case .unlocked:
                // A receipt describes one unlock event, not ongoing unlocked state.
                confirmations[id] = request
                DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                    guard let self, self.confirmations[id] == request else { return }
                    self.clearConfirmation(id)
                    self.app.updateIcon()
                }
                finish("「\(peer.name)」已自动解锁进入桌面。", kind: .success, menuTitle: "已自动解锁")
            case .notLocked:
                finish("「\(peer.name)」未检测到锁屏，已跳过指纹解锁。", kind: .information, menuTitle: "对方未锁屏")
            case .noAccessibility:
                finish("请到「\(app.displayName(for: peer))」的唤邻中点设备旁的“…” → “开启辅助功能权限…”。只需亮屏可选“仅亮屏”。",
                       showSteps: true)
            case .credentialUnavailable:
                finish("请到「\(app.displayName(for: peer))」的唤邻中点设备旁的“…” → “更新本机解锁密码…”。请勿在本机输入对方密码。",
                       showSteps: true)
            default:
                finish(outcome.message, kind: outcome == .cancelled || outcome == .busy ? .information : .warning)
            }
        }
    }
}

// MARK: One-shot local credential submission and desktop unlock confirmation
extension TouchAccess {
    private func issueTicket(_ request: UUID, peer id: UUID, local: UUID, binding: Data) {
        guard let grant = authorizedGrant(id) else {
            send(.result(id: request, outcome: .denied), to: id); return
        }
        guard let state = ConsoleState.current() else {
            send(.result(id: request, outcome: .unavailable), to: id); return
        }
        guard state.locked else {
            send(.result(id: request, outcome: state.desktop ? .notLocked : .unavailable), to: id); return
        }
        guard LockScreenUnlocker.hasAccessibility else {
            send(.result(id: request, outcome: .noAccessibility), to: id); return
        }
        guard LocalCredential.hasMatchingRecord(grant.credentialID, local: local, peer: id, key: grant.key) else {
            send(.result(id: request, outcome: .credentialUnavailable), to: id); return
        }
        guard ticket == nil, observation == nil, !submittingUnlock,
              lastRequest[id].map({ $0 + .seconds(2) <= .now }) ?? true else {
            send(.result(id: request, outcome: .busy), to: id); return
        }
        lastRequest[id] = .now
        let value = TouchTicket(request: request, lock: lockID, controller: id, receiver: local,
                                key: grant.key, binding: binding)
        ticket = (id, state.auditID, value)
        events.notice("Touch challenge issued for locked console session")
        send(.challenge(value.challenge), to: id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard self?.ticket?.value.challenge == value.challenge else { return }
            self?.invalidateReceiver(id, reason: .expired)
        }
    }

    private func receiveProof(_ request: UUID, signature: Data, peer id: UUID, local: UUID, binding: Data) {
        guard var pending = ticket, pending.peer == id, pending.value.challenge.id == request else { return }
        ticket = nil
        guard let grant = authorizedGrant(id), let state = ConsoleState.current(), state.locked,
              state.auditID == pending.session,
              pending.value.consume(id: request, signature: signature, lock: lockID,
                                    allowedKey: grant.key, binding: binding) else {
            send(.result(id: request, outcome: .stale), to: id); return
        }
        guard LockScreenUnlocker.hasAccessibility else {
            send(.result(id: request, outcome: .noAccessibility), to: id); return
        }
        let currentLock = lockID
        let auditSession = state.auditID
        let application = AccessApplication(peer: id, id: request, key: grant.key, binding: binding)
        observation = UnlockObservation(application: application, lock: currentLock, session: auditSession)
        waitingAnnounced = false
        submittingUnlock = true

        Task { [weak self] in
            guard let self else { return }
            defer { self.submittingUnlock = false }
            events.notice("Touch proof verified, attempting targeted loginwindow submission")
            let submission = await LockScreenUnlocker.submit(
                auditID: auditSession,
                stillValid: { [weak self] in
                    guard let self else { return false }
                    return self.observation?.application == application
                        && self.lockID == currentLock
                        && self.sessions[id] == binding
                        && self.authorizedGrant(id) == grant
                },
                readPassword: {
                    try LocalCredential.withPassword(grant.credentialID, local: local, peer: id, key: grant.key) { $0 }
                }
            )
            // If com.apple.screenIsUnlocked already resolved this observation, nothing more to send.
            events.notice("LockScreenUnlocker finished: \(String(describing: submission), privacy: .public)")
            guard self.observation?.application == application else { return }
            switch submission {
            case .submitted:
                if !self.waitingAnnounced {
                    self.waitingAnnounced = true
                    self.send(.result(id: request, outcome: .awaitingUnlock), to: id)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
                    guard self?.observation?.application == application else { return }
                    self?.invalidateReceiver(id, reason: .unlockFailed)
                }
            case .noAccessibility:
                self.invalidateReceiver(id, reason: .noAccessibility)
            case .targetNotReady:
                self.invalidateReceiver(id, reason: .targetNotReady)
            case .credentialUnavailable:
                self.invalidateReceiver(id, reason: .credentialUnavailable)
            case .submitFailed:
                self.invalidateReceiver(id, reason: .submitFailed)
            case .stale:
                self.invalidateReceiver(id, reason: .stale)
            }
        }
    }

    private func sign(_ challenge: TouchChallenge, peer: Neighbor, local: UUID, binding: Data) {
        let id = peer.id
        guard outbound?.matches(peer: id, request: challenge.id, binding: binding) == true,
              canApprove(id),
              let payload = challenge.payload(controller: local, receiver: id, binding: binding),
              outbound?.advance(to: .signing) == true else { return }
        app.updateIcon()
        Task { [weak self] in
            guard let self, self.outbound?.id == challenge.id else { return }
            do {
                guard self.desktop else { throw Problem(TouchOutcome.stale.message) }
                let signature = try await self.signer.sign(payload, peerName: peer.name)
                guard self.outbound?.matches(peer: id, request: challenge.id, binding: binding) == true,
                      self.sessions[id] == binding, self.desktop, self.canApprove(id),
                      self.outbound?.advance(to: .signed) == true else { throw Problem(TouchOutcome.stale.message) }
                self.proofSentAt = .now
                self.send(.proof(id: challenge.id, signature: signature), to: id)
                events.notice("Touch ID approved, signed proof sent")
                self.app.updateIcon()
            } catch {
                guard self.outbound?.id == challenge.id else { return }
                self.send(.cancel(challenge.id), to: id)
                self.finish(error.localizedDescription)
            }
        }
    }

    func begin(_ request: UnlockRequest, automatic: Bool) {
        guard sessions[request.peer] == request.binding, canApprove(request.peer) else { return }
        guard !prompting, !app.occupied else {
            if !automatic { notice("正在处理其他请求，本次仅亮屏。") }
            return
        }
        guard desktop else {
            if !automatic { notice("本机桌面尚未就绪，本次仅亮屏。") }
            return
        }
        outbound = request
        manualRequest = !automatic
        proofSentAt = nil
        app.updateIcon()
        events.notice("Starting Touch ID unlock request, automatic=\(automatic)")
        send(.begin(request.id), to: request.peer)
        scheduleTimeout(request.id, seconds: 20)
    }

    private func scheduleTimeout(_ request: UUID, seconds: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds)) { [weak self] in
            guard let self, let current = self.outbound, current.id == request, .now >= current.expires else { return }
            self.send(.cancel(request), to: current.peer)
            self.finish("本次请求超时，未确认自动解锁。")
        }
    }

    func cancel(_ id: UUID) {
        if let application = applying, application.peer == id {
            applying = nil
            send(.withdrawAccess(application.id), to: id)
            notice("已撤回解锁授权申请。")
            app.updateIcon()
        }
        if let request = outbound, request.peer == id {
            send(.cancel(request.id), to: id)
            finish("已取消本次解锁请求。", kind: .information)
        }
    }

    private func finish(_ status: String, kind: TransientNotice.Kind = .warning, menuTitle: String? = nil, showSteps: Bool = false) {
        let reveal = showSteps && manualRequest && desktop
        signer.cancel()
        outbound = nil
        manualRequest = false
        proofSentAt = nil
        notice(status, kind: kind, menuTitle: menuTitle)
        app.updateIcon()
        // A manual attempt from the menu has no visible window for recovery.
        // Passive edge gestures must never bring a window to the foreground.
        if reveal { app.openMain() }
    }
}

// MARK: Explicit, revocable permission and local credential setup on the receiving Mac
extension TouchAccess {
    func requestAccess(_ peer: Neighbor) {
        guard desktop, !prompting, !app.occupied, !canApprove(peer.id), relinquishing[peer.id] == nil,
              let key = ownKey, let binding = sessions[peer.id] else { explain(peer); return }
        let session = lockID
        app.occupied = true
        NSApp.activate(ignoringOtherApps: true)
        let response = PermissionGuidance.application(to: app.displayName(for: peer)).runModal()
        app.occupied = false
        guard response == .alertFirstButtonReturn else { return }
        // Opening a modal runs an event loop. Consent must not follow a reconnect
        // or another login session, and the two minutes start only after Send.
        guard desktop, session == lockID, sessions[peer.id] == binding, ownKey == key,
              device(peer.id)?.publicKey == peer.publicKey, !prompting, !canApprove(peer.id) else {
            notice("设备或授权状态有变化，请核对后重新申请。")
            return
        }
        let request = AccessApplication(peer: peer.id, key: key, binding: binding)
        applying = request
        send(.requestAccess(request.id), to: peer.id)
        notice("申请已发出，请在对方 Mac 的唤邻中点“审核申请”。", menuTitle: "等待对方审核")
        app.openMain()
        app.updateIcon()
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
            guard let self, self.applying == request else { return }
            self.applying = nil
            self.send(.withdrawAccess(request.id), to: peer.id)
            self.notice(AccessReply.expired.message, kind: .warning, menuTitle: "申请已超时…")
            self.app.updateIcon()
        }
    }

    private func receiveApplication(_ request: UUID, peer: Neighbor, binding: Data) {
        let id = peer.id
        guard desktop, peer.allowsWake, let key = offers[id] else {
            send(.accessReply(id: request, decision: .unavailable), to: id); return
        }
        if authorizedGrant(id) != nil {
            updatePermission(peer)
            send(.accessReply(id: request, decision: .approved), to: id)
            return
        }
        guard !prompting, !app.occupied, !app.menuVisible, NSApp.modalWindow == nil,
              lastInvitation[id].map({ $0 + .seconds(15) <= .now }) ?? true else {
            send(.accessReply(id: request, decision: .busy), to: id); return
        }
        lastInvitation[id] = .now
        let record = AccessApplication(peer: id, id: request, key: key, binding: binding)
        startReview(record, incoming: true)
        panel = AuthorizationPanel(peerName: app.displayName(for: peer)) { [weak self] review in
            guard let self, self.reviewing == record else { return }
            if review { self.manage(peer) } else { self.endReview(.declined) }
        }
        app.notices.show("「\(peer.name)」正在申请自动解锁授权。", menuTitle: "有待审核的解锁申请…", duration: 120)
        app.updateIcon()
        panel?.present(over: app.authorizationAnchor)
    }

    private func startReview(_ record: AccessApplication, incoming: Bool) {
        received = incoming
        reviewing = record
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
            guard let self, self.reviewing == record else { return }
            self.endReview(.expired)
        }
    }

    private func endReview(_ decision: AccessReply) {
        guard let record = reviewing else { return }
        let needsReply = received
        reviewing = nil
        received = false
        panel?.dismiss()
        panel = nil
        if let formDialog, NSApp.modalWindow === formDialog { NSApp.abortModal() }
        formDialog = nil
        if let dialog, NSApp.modalWindow === dialog.window { NSApp.abortModal() }
        dialog = nil
        if needsReply && sessions[record.peer] == record.binding {
            send(.accessReply(id: record.id, decision: decision), to: record.peer)
        }
        switch decision {
        case .approved: notice("已保存本机解锁凭据并开启授权，可随时在设备菜单撤销。", kind: .success, menuTitle: "已授权对方")
        case .declined: notice("已拒绝本次授权申请。")
        case .expired: notice("申请已过期，未保存密码。", kind: .warning)
        case .unavailable: notice("本机验证未通过或设备状态已改变，未保存密码。", kind: .warning)
        default: notice("已取消，本次未授权。")
        }
        app.updateIcon()
    }

    func manage(_ peer: Neighbor) {
        guard desktop, !app.occupied, let current = device(peer.id) else { return }
        app.occupied = true
        defer { app.occupied = false }

        if let grant = current.touchGrant {
            let alert = AppIdentity.makeAlert()
            NSApp.activate(ignoringOtherApps: true)
            alert.messageText = "管理「\(app.displayName(for: current))」的自动解锁授权"
            let date = grant.grantedAt.formatted(date: .abbreviated, time: .shortened)
            let hasAccess = LockScreenUnlocker.hasAccessibility
            let configured = app.deviceID.map {
                LocalCredential.hasMatchingRecord(grant.credentialID, local: $0, peer: current.id, key: grant.key)
            } ?? false
            let credentialState = configured ? "已配置，修改账户密码后请更新" : "未找到匹配记录，请更新密码"
            let axText = hasAccess ? "已开启" : "未开启（只亮屏无需开启）"
            alert.informativeText = """
            授权时间　　\(date)
            辅助功能　　\(axText)
            解锁密码　　\(credentialState)

            对方每次通过 Touch ID 后，唤邻会在这台 Mac 的锁屏界面填写并提交密码。撤销会删除为对方保存的密码，保留配对和亮屏。
            """
            alert.addButton(withTitle: "保留授权")
            alert.addButton(withTitle: hasAccess ? "更新登录密码…" : "开启辅助功能…")
            alert.addButton(withTitle: "撤销并删除密码").hasDestructiveAction = true
            dialog = alert
            let response = alert.runModal()
            dialog = nil
            guard device(peer.id)?.touchGrant == grant else { return }
            switch response {
            case .alertSecondButtonReturn:
                if hasAccess {
                    app.occupied = false
                    updatePassword(current)
                } else {
                    app.explainAccessibility()
                }
            case .alertThirdButtonReturn:
                revoke(current.id)
            default:
                break
            }
            return
        }

        guard current.allowsWake, let key = offers[peer.id], let binding = sessions[peer.id] else {
            notice("请先允许对方唤醒本机，并确认对方已连接且支持 Touch ID。")
            return
        }
        if reviewing == nil {
            guard !prompting else { return }
            startReview(AccessApplication(peer: peer.id, key: key, binding: binding), incoming: false)
        }
        guard let record = reviewing, record.peer == current.id else { return }
        panel?.dismiss()
        panel = nil
        let form = AuthorizationDialog(mode: .approve(peerName: app.displayName(for: current), incoming: received),
                                       expires: record.expires)
        formDialog = form
        let approval = form.runModalForm(over: app.authorizationAnchor)
        formDialog = nil
        guard reviewing == record else { return }
        guard var approval else {
            endReview(received ? .declined : .cancelled)
            return
        }
        authorize(record, approval: &approval)
    }

    func updatePassword(_ peer: Neighbor) {
        guard desktop, !app.occupied, !prompting, let local = app.deviceID,
              let current = device(peer.id), let existing = current.touchGrant else { return }
        app.occupied = true
        defer { app.occupied = false }
        let session = lockID
        let form = AuthorizationDialog(mode: .updatePassword(peerName: app.displayName(for: current)))
        formDialog = form
        let submitted = form.runModalForm(over: app.authorizationAnchor)
        formDialog = nil
        guard var approval = submitted else { return }
        defer { approval.password.resetBytes(in: approval.password.startIndex..<approval.password.endIndex) }
        guard session == lockID, desktop, LockScreenUnlocker.hasAccessibility else {
            notice("本机状态或辅助功能权限已变化，未更新密码。")
            return
        }
        saveUpdatedPassword(&approval.password, local: local, peerID: current.id, existing: existing)
    }

    private func saveUpdatedPassword(_ password: inout Data, local: UUID, peerID: UUID, existing: TouchGrant) {
        guard let index = app.devices.firstIndex(where: { $0.id == peerID }),
              app.devices[index].touchGrant == existing else {
            password.resetBytes(in: password.startIndex..<password.endIndex)
            notice("设备授权状态已变化，请重新检查。")
            return
        }
        do {
            let credentialID = try LocalCredential.save(local: local, peer: peerID, key: existing.key, password: &password)
            app.devices[index].touchGrant = TouchGrant(key: existing.key, credentialID: credentialID,
                                                       grantedAt: existing.grantedAt)
            Store.neighbors = app.devices
            updatePermission(app.devices[index])
            do {
                try LocalCredential.delete(existing.credentialID)
                notice("已更新本机解锁密码。", kind: .success)
            } catch {
                notice("密码已更新，但钥匙串中的旧记录未能删除。请在本机“钥匙串访问”中核对。", kind: .warning)
            }
            app.updateIcon()
        } catch {
            notice(error.localizedDescription, kind: .warning)
        }
    }

    private func stillReviewing(_ record: AccessApplication) -> Bool {
        let id = record.peer
        return reviewing == record && desktop && LockScreenUnlocker.hasAccessibility
            && device(id)?.allowsWake == true && device(id)?.touchGrant == nil
            && record.matches(peer: id, request: record.id, key: offers[id], binding: sessions[id])
    }

    private func authorize(_ record: AccessApplication, approval: inout AuthorizationDialog.Approval) {
        defer { approval.password.resetBytes(in: approval.password.startIndex..<approval.password.endIndex) }
        guard stillReviewing(record), let local = app.deviceID else {
            endReview(.unavailable)
            return
        }
        completeGrant(record, local: local, password: &approval.password)
    }

    private func completeGrant(_ record: AccessApplication, local: UUID, password: inout Data) {
        guard stillReviewing(record),
              let index = app.devices.firstIndex(where: { $0.id == record.peer }) else {
            password.resetBytes(in: password.startIndex..<password.endIndex)
            endReview(.unavailable)
            return
        }
        do {
            let credentialID = try LocalCredential.save(local: local, peer: record.peer,
                                                        key: record.key, password: &password)
            app.devices[index].touchGrant = TouchGrant(key: record.key, credentialID: credentialID)
            approvedApplications[record.peer] = received ? record.id : nil
            Store.neighbors = app.devices
            updatePermission(app.devices[index])
            endReview(.approved)
        } catch {
            endReview(.unavailable)
            notice(error.localizedDescription, kind: .warning)
        }
    }

    /// A failed deletion still revokes access. Preserve its warning in the caller.
    @discardableResult func revoke(_ id: UUID) -> Bool {
        guard let index = app.devices.firstIndex(where: { $0.id == id }) else { return false }
        defer { app.updateIcon() }
        let name = app.devices[index].name
        let credential = app.devices[index].touchGrant?.credentialID
        approvedApplications[id] = nil
        if reviewing?.peer == id { endReview(.cancelled) }
        app.devices[index].touchGrant = nil
        Store.neighbors = app.devices
        updatePermission(app.devices[index])
        if let credential {
            do {
                try LocalCredential.delete(credential)
                notice("已撤销「\(name)」的指纹授权，并删除本机保存的解锁密码。")
            } catch {
                notice(error.localizedDescription, kind: .warning)
                return false
            }
        }
        return true
    }

    private func clearAuto(_ id: UUID) {
        guard let index = app.devices.firstIndex(where: { $0.id == id }), app.devices[index].touchOnWake == true else { return }
        app.devices[index].touchOnWake = nil
        Store.neighbors = app.devices
    }

    func relinquish(_ peer: Neighbor) {
        guard desktop, canApprove(peer.id), let binding = sessions[peer.id], !app.occupied else { return }
        app.occupied = true
        defer { app.occupied = false }
        let alert = AppIdentity.makeAlert()
        alert.messageText = "放弃「\(app.displayName(for: peer))」授予的自动解锁权限？"
        alert.informativeText = "放弃后，对方会删除为本机保存的解锁凭据。以后需要重新申请，普通亮屏不受影响。"
        alert.addButton(withTitle: "保留权限")
        alert.addButton(withTitle: "放弃权限").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        guard sessions[peer.id] == binding, desktop, canApprove(peer.id) else { notice("连接或授权已改变，请重新检查权限。"); return }
        cancel(peer.id)
        let token = UUID()
        relinquishing[peer.id] = token
        clearAuto(peer.id)
        send(.endGrant, to: peer.id)
        notice("已发送放弃权限请求。")
        app.updateIcon()
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.relinquishing[peer.id] == token else { return }
            self.relinquishing[peer.id] = nil
            self.notice("没有收到撤销确认，请检查连接后重试。", kind: .warning)
            self.app.updateIcon()
        }
    }

    func resetSigningKey() {
        guard !prompting, desktop else { return }
        let alert = AppIdentity.makeAlert()
        alert.messageText = "重置本机的 Touch ID 签名密钥？"
        alert.informativeText = "重置后，其他 Mac 会移除旧授权与对应凭据，需要重新授权。普通唤醒不受影响。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "重置密钥").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn, !prompting, desktop else { return }
        do {
            try signer.reset()
            for id in sessions.keys { send(.endGrant, to: id) }
            ownKey = nil
            permitted.removeAll()
            for peer in app.devices { clearAuto(peer.id) }
            loadSigner()
            for id in sessions.keys { send(.offer(key: ownKey), to: id) }
            notice(signerProblem ?? "已重置指纹密钥，请重新申请解锁授权。")
            app.updateIcon()
        } catch { notice(error.localizedDescription, kind: .warning) }
    }

    func explain(_ device: Neighbor) {
        let status: String
        if !app.isConnected(device) {
            status = "请先解锁两台 Mac，等设备显示“已加密直连”。"
        } else if !device.allowsWake {
            status = "要让对方解锁这台 Mac，请先点设备旁的“…”并勾选“允许对方唤醒本机”。"
        } else if !hasTouchID {
            status = (signerProblem ?? "本机没有可用的 Touch ID。") + "作为被解锁的 Mac 不需要指纹传感器。"
        } else {
            status = "只点亮屏幕无需密码或辅助功能。"
        }
        app.alert("指纹自动解锁", """
        \(status)

        在按指纹的 Mac 上，点“申请授权” → “发送申请”。这台 Mac 不需要对方的密码。

        在被解锁的 Mac 上，2 分钟内点“审核申请”。辅助功能用于操作锁屏密码框。核对设备后，在这台 Mac 上完成授权。密码只保存在该机钥匙串。

        获准后点“立即唤醒”，对方锁屏时会提示验证指纹。选“仅亮屏”可跳过验证。
        """)
    }
}

/// Do not treat an absent lock flag as proof of an unlock. A matching audit
/// session, foreground desktop and a separate unlock notification are required.
struct ConsoleState {
    let auditID: UInt64
    let locked: Bool
    let desktop: Bool

    @MainActor static func current(requireAwakeDisplay: Bool = true) -> ConsoleState? {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              session[kCGSessionLoginDoneKey as String] as? Bool == true,
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              (session[kCGSessionUserIDKey as String] as? NSNumber)?.uint32Value == getuid(),
              let audit = session["kCGSSessionAuditIDKey"] as? NSNumber,
              !requireAwakeDisplay || CGDisplayIsAsleep(CGMainDisplayID()) == 0 || Panel.current().contains(where: {
                  CGDisplayIsOnline($0.display) != 0 && CGDisplayIsAsleep($0.display) == 0
              }) else { return nil }
        let flag = session["CGSSessionScreenIsLocked"]
        guard flag == nil || flag is Bool else { return nil }
        let locked = flag as? Bool == true
        let front = NSWorkspace.shared.frontmostApplication
        let desktop = !locked && front?.isActive == true && front?.isTerminated == false &&
            front?.bundleIdentifier != nil && front?.bundleIdentifier != "com.apple.loginwindow"
        return ConsoleState(auditID: audit.uint64Value, locked: locked, desktop: desktop)
    }
}
