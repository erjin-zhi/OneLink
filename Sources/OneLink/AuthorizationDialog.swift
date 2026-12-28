import AppKit

private final class DialogButton: NSButton {
    override var acceptsFirstResponder: Bool { isEnabled && !isHidden }
}

private final class DialogCardView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        NSColor.controlBackgroundColor.withAlphaComponent(0.74).setFill()
        path.fill()
        NSColor.separatorColor.withAlphaComponent(0.24).setStroke()
        path.lineWidth = 0.8
        path.stroke()
    }
}

/// Local approval only. Opening System Settings never grants a paired device access.
@MainActor
final class AuthorizationDialog: NSPanel, NSWindowDelegate {
    enum Mode {
        case approve(peerName: String, incoming: Bool)
        case updatePassword(peerName: String)
    }

    struct Approval {
        var password: Data
    }

    private let mode: Mode
    private let expires: ContinuousClock.Instant?
    private var lastAccess: Bool?
    private var expired = false
    private var accessError = false
    private let accountName = NSUserName()
    private let owlMark = OwlMark(frame: NSRect(x: 0, y: 0, width: 52, height: 52))
    private let accessibilityIcon = NSImageView()
    private let accessibilityTitle = NSTextField(labelWithString: "1   开启本机辅助功能")
    private let accessibilityDetail = NSTextField(labelWithString: "")
    private let accessibilityButton = DialogButton()
    private let accessGuide = NSTextField(wrappingLabelWithString: "")
    private let passwordLabel = NSTextField(labelWithString: "")
    private let passwordField = NSSecureTextField()
    private let errorRow = NSStackView()
    private let errorIcon = NSImageView()
    private let errorField = NSTextField(wrappingLabelWithString: "")
    private let footerHint = NSTextField(labelWithString: "")
    private let cancelButton = DialogButton()
    private let confirmButton = DialogButton()
    private var monitorTimer: Timer?
    private var result: Approval?

    private static let dialogWidth: CGFloat = 490
    private static let basePasswordHelp = "必填。\(PermissionGuidance.storage)"

    init(mode: Mode, expires: ContinuousClock.Instant? = nil) {
        self.mode = mode
        self.expires = expires
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.dialogWidth, height: 340),
                   styleMask: [.titled, .closable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = true
        // Do not cover the System Settings switches when the user leaves this form.
        isFloatingPanel = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        delegate = self
        switch mode {
        case .approve(let peerName, _):
            title = "授权「\(peerName)」自动解锁本机"
        case .updatePassword(let peerName):
            title = "更新「\(peerName)」使用的本机解锁密码"
        }
        buildForm()
        refreshAccessibilityStatus(clearResolvedError: false)
        updateWindowSize(preserveTopLeft: false)
    }

    func runModalForm(over window: NSWindow? = nil) -> Approval? {
        updateWindowSize(preserveTopLeft: false)
        placeForAuthorization(over: window)
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshAccessibilityStatus(clearResolvedError: true)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .modalPanel)
        monitorTimer = timer
        defer {
            monitorTimer?.invalidate()
            monitorTimer = nil
            result = nil
            passwordField.stringValue = ""
            orderOut(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        initialFirstResponder = LockScreenUnlocker.hasAccessibility ? passwordField : accessibilityButton
        _ = NSApp.runModal(for: self)
        return result
    }

    private func buildForm() {
        guard let content = contentView else { return }

        let headingText: String
        let peerLine: String
        let summaryText: String
        let cancelTitle: String
        let confirmTitle: String
        switch mode {
        case .approve(let peerName, let incoming):
            headingText = "允许对方用指纹解锁这台 Mac？"
            peerLine = (incoming ? "申请设备：" : "授权给：") + peerName
            summaryText = "对方通过 Touch ID 后，唤邻会填写本机锁屏密码框并用系统回车提交。解锁时请勿切换窗口。只授权给可信设备，\(incoming ? "拒绝" : "取消")不影响亮屏。"
            cancelTitle = incoming ? "拒绝申请" : "取消"
            confirmTitle = "保存并允许"
        case .updatePassword(let peerName):
            headingText = "更新本机自动解锁密码"
            peerLine = "已授权设备：\(peerName)"
            summaryText = "请输入这台 Mac 更改后的登录密码。保存后，对方通过指纹验证时，唤邻会在本机锁屏界面填写并提交新密码。"
            cancelTitle = "取消"
            confirmTitle = "保存新密码"
        }

        // 1. Header: OwlMark + single-line title + middle-truncated peer name
        owlMark.translatesAutoresizingMaskIntoConstraints = false
        owlMark.setAccessibilityElement(false)
        NSLayoutConstraint.activate([
            owlMark.widthAnchor.constraint(equalToConstant: 52),
            owlMark.heightAnchor.constraint(equalToConstant: 52)
        ])

        let heading = NSTextField(labelWithString: headingText)
        heading.font = .systemFont(ofSize: 17, weight: .semibold)
        heading.textColor = .labelColor
        heading.lineBreakMode = .byTruncatingTail

        let peerSubtitle = NSTextField(labelWithString: peerLine)
        peerSubtitle.font = .systemFont(ofSize: 13, weight: .medium)
        peerSubtitle.textColor = .secondaryLabelColor
        peerSubtitle.lineBreakMode = .byTruncatingMiddle
        peerSubtitle.toolTip = peerLine

        let titleStack = NSStackView(views: [heading, peerSubtitle])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 3

        let headerRow = NSStackView(views: [owlMark, titleStack])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 14

        // 2. Concise wrapping summary with explicit preferredMaxLayoutWidth
        let contentWidth = Self.dialogWidth - 48
        let summary = NSTextField(wrappingLabelWithString: summaryText)
        summary.font = .systemFont(ofSize: 12.5)
        summary.textColor = .secondaryLabelColor
        summary.preferredMaxLayoutWidth = contentWidth

        // 3. Grouped card matching SettingsWindow's visual style
        let card = DialogCardView()
        card.translatesAutoresizingMaskIntoConstraints = false

        // Card Section A: Accessibility permission row
        accessibilityIcon.translatesAutoresizingMaskIntoConstraints = false
        accessibilityIcon.imageScaling = .scaleProportionallyUpOrDown
        accessibilityIcon.setAccessibilityElement(false)
        NSLayoutConstraint.activate([
            accessibilityIcon.widthAnchor.constraint(equalToConstant: 18),
            accessibilityIcon.heightAnchor.constraint(equalToConstant: 18)
        ])

        accessibilityTitle.font = .systemFont(ofSize: 13, weight: .medium)
        accessibilityDetail.font = .systemFont(ofSize: 12)
        accessibilityDetail.textColor = .secondaryLabelColor

        let axLabels = NSStackView(views: [accessibilityTitle, accessibilityDetail])
        axLabels.orientation = .vertical
        axLabels.alignment = .leading
        axLabels.spacing = 2

        let axLeft = NSStackView(views: [accessibilityIcon, axLabels])
        axLeft.orientation = .horizontal
        axLeft.alignment = .centerY
        axLeft.spacing = 10

        accessibilityButton.bezelStyle = .rounded
        accessibilityButton.controlSize = .regular
        accessibilityButton.target = self
        accessibilityButton.action = #selector(openAccessibility)
        accessibilityButton.setAccessibilityHelp(PermissionGuidance.instructions)
        accessibilityButton.setContentHuggingPriority(.required, for: .horizontal)
        accessibilityButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        let axSpacer = NSView()
        axSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let axRow = NSStackView(views: [axLeft, axSpacer, accessibilityButton])
        axRow.orientation = .horizontal
        axRow.alignment = .centerY
        axRow.spacing = 10

        let reason = NSTextField(wrappingLabelWithString: PermissionGuidance.reason)
        let storage = NSTextField(wrappingLabelWithString: PermissionGuidance.storage + "可在“管理授权”中删除。")
        for field in [reason, accessGuide, storage] {
            field.font = .systemFont(ofSize: 12)
            field.textColor = .secondaryLabelColor
            field.preferredMaxLayoutWidth = contentWidth - 36
        }
        accessGuide.textColor = .labelColor
        let accessSection = NSStackView(views: [axRow, reason, accessGuide])
        accessSection.orientation = .vertical
        accessSection.alignment = .leading
        accessSection.spacing = 7

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false

        // Card Section B: Local account login password field
        passwordLabel.stringValue = "2   输入这台 Mac 的登录密码（\(accountName)）"
        passwordLabel.toolTip = passwordLabel.stringValue
        passwordLabel.font = .systemFont(ofSize: 13, weight: .medium)
        passwordLabel.lineBreakMode = .byTruncatingMiddle

        passwordField.translatesAutoresizingMaskIntoConstraints = false
        passwordField.font = .systemFont(ofSize: 13)
        passwordField.placeholderString = "输入这台 Mac 的登录密码"
        passwordField.setAccessibilityTitleUIElement(passwordLabel)
        passwordField.setAccessibilityLabel("当前账户 \(accountName) 登录密码，必填")
        passwordField.setAccessibilityRequired(true)
        passwordField.setAccessibilityHelp(Self.basePasswordHelp)
        passwordField.heightAnchor.constraint(equalToConstant: 26).isActive = true

        let passwordSection = NSStackView(views: [passwordLabel, passwordField, storage])
        passwordSection.orientation = .vertical
        passwordSection.alignment = .leading
        passwordSection.spacing = 8

        let cardStack = NSStackView(views: [accessSection, divider, passwordSection])
        cardStack.orientation = .vertical
        cardStack.alignment = .leading
        cardStack.spacing = 13
        cardStack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(cardStack)

        NSLayoutConstraint.activate([
            cardStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            cardStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            cardStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            cardStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -15),
            accessSection.widthAnchor.constraint(equalTo: cardStack.widthAnchor),
            axRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor),
            reason.widthAnchor.constraint(equalTo: cardStack.widthAnchor),
            accessGuide.widthAnchor.constraint(equalTo: cardStack.widthAnchor),
            divider.widthAnchor.constraint(equalTo: cardStack.widthAnchor),
            passwordSection.widthAnchor.constraint(equalTo: cardStack.widthAnchor),
            passwordLabel.widthAnchor.constraint(equalTo: passwordSection.widthAnchor),
            storage.widthAnchor.constraint(equalTo: passwordSection.widthAnchor),
            passwordField.widthAnchor.constraint(equalTo: passwordSection.widthAnchor)
        ])

        // 4. Dynamic inline error row (collapsed when hidden so there is no dead whitespace)
        errorIcon.translatesAutoresizingMaskIntoConstraints = false
        errorIcon.image = NSImage(systemSymbolName: "exclamationmark.circle.fill", accessibilityDescription: nil)
        errorIcon.contentTintColor = .systemRed
        errorIcon.imageScaling = .scaleProportionallyUpOrDown
        errorIcon.setAccessibilityElement(false)
        NSLayoutConstraint.activate([
            errorIcon.widthAnchor.constraint(equalToConstant: 15),
            errorIcon.heightAnchor.constraint(equalToConstant: 15)
        ])

        errorField.font = .systemFont(ofSize: 12, weight: .medium)
        errorField.textColor = .systemRed
        errorField.preferredMaxLayoutWidth = contentWidth - 22

        errorRow.setViews([errorIcon, errorField], in: .leading)
        errorRow.orientation = .horizontal
        errorRow.alignment = .top
        errorRow.spacing = 6
        errorRow.isHidden = true

        // Count down against the request's actual deadline, including time in Settings.
        footerHint.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        footerHint.textColor = .secondaryLabelColor
        footerHint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        cancelButton.title = cancelTitle
        cancelButton.bezelStyle = .rounded
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.target = self
        cancelButton.action = #selector(cancelForm)
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 84).isActive = true

        confirmButton.title = confirmTitle
        confirmButton.bezelStyle = .rounded
        confirmButton.keyEquivalent = "\r"
        confirmButton.target = self
        confirmButton.action = #selector(submitForm)
        confirmButton.translatesAutoresizingMaskIntoConstraints = false
        confirmButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 98).isActive = true

        let footerSpacer = NSView()
        footerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let footerRow = NSStackView(views: [footerHint, footerSpacer, cancelButton, confirmButton])
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 8

        // Root vertical stack (38pt top inset leaves clean room for traffic-light buttons)
        let rootStack = NSStackView(views: [headerRow, summary, card, errorRow, footerRow])
        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 14
        rootStack.setCustomSpacing(12, after: headerRow)
        rootStack.setCustomSpacing(16, after: card)
        rootStack.detachesHiddenViews = true
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: content.topAnchor, constant: 38),
            rootStack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            rootStack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            rootStack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            rootStack.widthAnchor.constraint(equalToConstant: contentWidth),
            headerRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            summary.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            card.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            errorRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            footerRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor)
        ])

        accessibilityButton.nextKeyView = passwordField
        passwordField.nextKeyView = cancelButton
        cancelButton.nextKeyView = confirmButton
        confirmButton.nextKeyView = accessibilityButton
    }

    private func updateWindowSize(preserveTopLeft: Bool) {
        guard let content = contentView else { return }
        content.layoutSubtreeIfNeeded()
        let fitted = content.fittingSize
        let targetHeight = max(290, ceil(fitted.height))
        var nextFrame = frame
        if preserveTopLeft {
            nextFrame.origin.y += nextFrame.height - targetHeight
        }
        nextFrame.size = NSSize(width: Self.dialogWidth, height: targetHeight)
        setFrame(nextFrame, display: isVisible)
    }

    private func refreshAccessibilityStatus(clearResolvedError: Bool) {
        if let expires {
            let remaining = ContinuousClock.now.duration(to: expires).components
            let seconds = max(0, Int(remaining.seconds) + (remaining.attoseconds > 0 ? 1 : 0))
            let hint = seconds == 0 ? "已超时，请重新申请" : String(format: "剩余 %d:%02d", seconds / 60, seconds % 60)
            if hint != footerHint.stringValue { footerHint.stringValue = hint }
            footerHint.textColor = seconds < 20 ? .systemRed : .secondaryLabelColor
            if seconds == 0 {
                expired = true
                disableEntry()
                accessibilityButton.isEnabled = false
                return
            }
        } else {
            footerHint.stringValue = "可随时撤销授权"
        }
        let trusted = LockScreenUnlocker.hasAccessibility
        guard lastAccess != trusted else { return }
        let changed = lastAccess != nil
        lastAccess = trusted
        accessibilityIcon.image = NSImage(
            systemSymbolName: trusted ? "checkmark.circle.fill" : "hand.raised.fill",
            accessibilityDescription: nil
        )
        accessibilityIcon.contentTintColor = trusted ? .systemGreen : .systemOrange
        accessibilityDetail.stringValue = trusted ? "已开启，请继续第 2 步" : "尚未开启，仅自动解锁需要"
        accessibilityButton.title = "打开系统设置…"
        accessibilityButton.isHidden = trusted
        accessibilityButton.isEnabled = !trusted
        accessGuide.stringValue = trusted
            ? "开启系统权限不会自动授权给对方。请核对上方设备后再保存。"
            : PermissionGuidance.instructions + "返回后自动检查。"
        passwordLabel.textColor = trusted ? .labelColor : .secondaryLabelColor
        passwordField.placeholderString = trusted ? "输入这台 Mac 的登录密码" : "完成第 1 步后即可输入"
        if trusted {
            passwordField.isEnabled = true
            confirmButton.isEnabled = true
            if clearResolvedError, accessError { clearError() }
            if changed { makeFirstResponder(passwordField) }
        } else {
            disableEntry()
        }
        if changed { updateWindowSize(preserveTopLeft: true) }
    }

    private func disableEntry() {
        passwordField.abortEditing()
        passwordField.stringValue = ""
        passwordField.isEnabled = false
        confirmButton.isEnabled = false
    }

    private func showError(_ message: String, focus control: NSView) {
        accessError = control === accessibilityButton
        let prefixed = message.hasPrefix("错误：") ? message : "错误：" + message
        errorField.stringValue = prefixed
        errorRow.isHidden = false
        updateWindowSize(preserveTopLeft: true)
        if control === passwordField {
            passwordField.setAccessibilityHelp(prefixed + " " + Self.basePasswordHelp)
        }
        makeFirstResponder(control)
        if let editor = control as? NSTextField {
            editor.selectText(nil)
        }
        NSAccessibility.post(
            element: self,
            notification: .announcementRequested,
            userInfo: [
                .announcement: prefixed,
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
    }

    private func clearError() {
        accessError = false
        errorField.stringValue = ""
        errorRow.isHidden = true
        passwordField.setAccessibilityHelp(Self.basePasswordHelp)
        updateWindowSize(preserveTopLeft: true)
    }

    @objc private func openAccessibility() {
        guard !expired, !LockScreenUnlocker.hasAccessibility else { return }
        LockScreenUnlocker.openAccessibilitySettings()
    }

    @objc private func submitForm() {
        refreshAccessibilityStatus(clearResolvedError: false)
        guard !expired else { return }
        guard LockScreenUnlocker.hasAccessibility else {
            showError("请先在这台 Mac 上点“打开系统设置…”，允许唤邻使用辅助功能后再回来。",
                      focus: accessibilityButton)
            return
        }
        let rawPassword = passwordField.stringValue
        guard !rawPassword.isEmpty else {
            showError("请输入当前 Mac 账户「\(accountName)」的登录密码。", focus: passwordField)
            return
        }
        guard !rawPassword.utf8.contains(0), !rawPassword.utf8.contains(10), !rawPassword.utf8.contains(13),
              rawPassword.utf8.count <= 512 else {
            showError("密码不能包含换行或控制字符，请重新输入。", focus: passwordField)
            return
        }
        let verification = AccountPasswordCheck.verifyCurrentAccount(rawPassword)
        switch verification {
        case .invalidPassword:
            passwordField.stringValue = ""
            showError("输入的密码与当前登录账户「\(accountName)」不符，请重新输入。", focus: passwordField)
            return
        case .indeterminate:
            // A separate owner authentication cannot verify what the user typed.
            passwordField.stringValue = ""
            showError("系统无法核对这台 Mac 的登录密码，未保存。请确认本机账户可用后再试，或取消并只使用亮屏。",
                      focus: passwordField)
            return
        case .verified:
            clearError()
            let bytes = Data(rawPassword.utf8)
            passwordField.stringValue = ""
            result = Approval(password: bytes)
            finishModal()
        }
    }

    @objc private func cancelForm() {
        result = nil
        passwordField.stringValue = ""
        finishModal()
    }

    override func cancelOperation(_ sender: Any?) { cancelForm() }

    func windowWillClose(_ notification: Notification) {
        if NSApp.modalWindow === self {
            result = nil
            passwordField.stringValue = ""
            NSApp.stopModal()
        }
    }

    private func finishModal() {
        if NSApp.modalWindow === self {
            NSApp.stopModal()
        }
    }
}
