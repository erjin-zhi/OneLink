import AppKit

/// Keep local system access separate from the permission granted to a paired Mac.
enum PermissionGuidance {
    static let reason = "唤邻需要操作锁屏密码框。这项权限也能控制其他界面，请只授权给你信任的应用。"
    static let instructions = "在“隐私与安全性 → 辅助功能”中打开“唤邻”开关。若列表中没有唤邻，点“＋”从“应用程序”添加。"
    static let storage = "密码只存本机登录钥匙串，不发给对方。"

    @MainActor static func application(to name: String) -> NSAlert {
        let alert = AppIdentity.makeAlert()
        alert.messageText = "申请用本机指纹解锁「\(name)」？"
        alert.informativeText = "请先解锁两台 Mac。只想点亮屏幕，可以取消并直接点“立即唤醒”。"
        let steps = NSStackView()
        steps.orientation = .vertical
        steps.alignment = .leading
        steps.spacing = 10
        steps.edgeInsets = NSEdgeInsets(top: 5, left: 0, bottom: 3, right: 0)
        let lines = [
            ("1.circle.fill", "在这台 Mac 发送申请", "本机只验证指纹，无需开启辅助功能，也不用输入对方的密码。"),
            ("2.circle.fill", "在对方 Mac 上审核", "2 分钟内点“审核申请”，开启辅助功能。\n登录密码只在那台 Mac 上保存。")
        ]
        for (symbol, title, body) in lines {
            let icon = NSImageView()
            icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            icon.symbolConfiguration = .init(pointSize: 13, weight: .regular)
            icon.imageAlignment = .alignCenter
            icon.contentTintColor = .controlAccentColor
            icon.setAccessibilityElement(false)
            let header = NSTextField(labelWithString: title)
            header.font = .systemFont(ofSize: 13, weight: .semibold)
            // SF Symbols have optical alignment insets. Keep each glyph inside
            // a padded box and align it with the title, not the whole paragraph.
            let heading = NSStackView(views: [icon, header])
            heading.alignment = .centerY
            heading.spacing = 6
            let detail = NSTextField(wrappingLabelWithString: body)
            detail.font = .systemFont(ofSize: 12)
            detail.textColor = .secondaryLabelColor
            detail.preferredMaxLayoutWidth = 272
            let labels = NSStackView(views: [heading, detail])
            labels.orientation = .vertical
            labels.alignment = .trailing
            labels.spacing = 2
            NSLayoutConstraint.activate([
                icon.widthAnchor.constraint(equalToConstant: 18),
                icon.heightAnchor.constraint(equalToConstant: 19),
                header.widthAnchor.constraint(equalToConstant: 272),
                detail.widthAnchor.constraint(equalTo: header.widthAnchor)
            ])
            steps.addArrangedSubview(labels)
        }
        steps.setFrameSize(steps.fittingSize)
        alert.accessoryView = steps
        alert.addButton(withTitle: "发送申请")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        return alert
    }

    @MainActor static func explainSystemAccess() -> NSAlert {
        let alert = AppIdentity.makeAlert()
        alert.messageText = "为什么需要这台 Mac 的辅助功能权限？"
        alert.informativeText = """
        \(reason)

        打开系统设置，\(instructions)

        只需亮屏可以取消。关闭此权限会影响所有已获授权的设备，单独撤销某台设备请在“管理授权”中操作。
        """
        alert.addButton(withTitle: "打开系统设置…")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        return alert
    }
}

extension OneLink {
    func explainAccessibility() {
        guard NSApp.modalWindow == nil else { return }
        let previous = occupied
        occupied = true
        defer { occupied = previous }
        NSApp.activate(ignoringOtherApps: true)
        guard PermissionGuidance.explainSystemAccess().runModal() == .alertFirstButtonReturn,
              !LockScreenUnlocker.hasAccessibility else { return }
        LockScreenUnlocker.openAccessibilitySettings()
    }
}
