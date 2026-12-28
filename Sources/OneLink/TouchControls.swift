import LinkCore

/// The settings button and device menu must agree about the direction of a grant.
enum TouchControl {
    case apply, cancelApplication, displayOnly, cancelRequest, review, grant, manage, explain

    var label: (title: String, symbol: String, help: String) {
        switch self {
        case .apply: return ("申请授权", "touchid", "申请用本机 Touch ID 自动解锁对方 Mac")
        case .cancelApplication: return ("取消申请", "xmark.circle", "撤回本机发出的解锁授权申请")
        case .displayOnly: return ("仅亮屏", "sun.max", "只唤醒对方屏幕，不发起 Touch ID 自动解锁")
        case .cancelRequest: return ("取消请求", "xmark.circle", "停止本次指纹自动解锁")
        case .review: return ("审核申请", "person.badge.clock", "查看对方的解锁申请，在本机保存密码并允许，或拒绝")
        case .grant: return ("授权对方", "lock.shield", "保存本机登录密码，允许对方通过指纹验证后自动解锁本机")
        case .manage: return ("管理授权", "lock.shield", "管理本机解锁密码、辅助功能权限，或撤销授权")
        case .explain: return ("指纹说明", "questionmark.circle", "查看指纹自动解锁的设置要求")
        }
    }
}

extension OneLink {
    func manualWakeLabel(_ d: Neighbor) -> (title: String, symbol: String?, help: String) {
        if touch.canApprove(d.id) {
            return ("立即唤醒", "touchid", "唤醒对方屏幕。若对方已锁屏，验证本机 Touch ID 后自动解锁进入桌面。")
        }
        return ("立即唤醒", nil, "检查并唤醒对方屏幕。获授权后若对方锁屏，可验证本机指纹自动解锁。")
    }

    func outgoingControl(_ d: Neighbor) -> TouchControl {
        if touch.isActive(d.id) { return .cancelRequest }
        if touch.isRequesting(d.id) { return .cancelApplication }
        return touch.canApprove(d.id) ? .displayOnly : .apply
    }

    func incomingControl(_ d: Neighbor) -> TouchControl {
        if touch.hasIncoming(d.id) { return .review }
        return d.touchGrant == nil ? .grant : .manage
    }

    func primaryControl(_ d: Neighbor) -> TouchControl {
        let outbound = outgoingControl(d), inbound = incomingControl(d)
        if outbound == .cancelRequest { return outbound }
        if inbound == .review { return inbound }
        if outbound == .cancelApplication { return outbound }
        if isConnected(d) && touch.hasTouchID { return outbound }
        if d.touchGrant != nil || (d.allowsWake && touch.hasOffer(d.id)) { return inbound }
        return .explain
    }

    func controlEnabled(_ control: TouchControl, for d: Neighbor) -> Bool {
        let ready = isConnected(d) && !busy.contains(d.id) && !touch.prompting
        switch control {
        case .apply: return ready && touch.hasTouchID && outgoingControl(d) == control
        case .displayOnly: return canWake(d)
        case .cancelApplication, .cancelRequest: return outgoingControl(d) == control
        case .review, .manage: return incomingControl(d) == control
        case .grant: return ready && d.allowsWake && touch.hasOffer(d.id) && incomingControl(d) == .grant
        case .explain: return !touch.prompting
        }
    }

    func performControl(_ control: TouchControl, for d: Neighbor) {
        // A peer may have replied or disconnected while the menu was open.
        guard let current = devices.first(where: { $0.id == d.id }),
              controlEnabled(control, for: current) else { updateIcon(); return }
        switch control {
        case .apply: touch.requestAccess(current)
        case .cancelApplication, .cancelRequest: touch.cancel(current.id)
        case .displayOnly: connect(current, mode: .displayOnly)
        case .review, .grant, .manage: touch.manage(current)
        case .explain: touch.explain(current)
        }
    }
}
