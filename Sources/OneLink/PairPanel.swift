import AppKit

/// Non-modal so the connection can end the prompt on timeout or cancellation.
final class PairPanel: NSPanel, NSWindowDelegate {
    private var onAnswer: ((Bool) -> Void)?
    private let confirm = NSButton()
    private let instructions = NSTextField(labelWithString: "")
    private let lockPermission = NSButton(checkboxWithTitle: "允许对方锁定本机", target: nil, action: nil)
    var allowsLock: Bool { lockPermission.state == .on }

    init(name: String, code: String, incoming: Bool, supportsLock: Bool = true,
         onAnswer: @escaping (Bool) -> Void) {
        self.onAnswer = onAnswer
        super.init(contentRect: NSRect(x: 0, y: 0, width: 396, height: 380),
                   styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        delegate = self
        title = "唤邻配对"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        isFloatingPanel = true
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        guard let content = contentView else { return }

        content.addSubview(OwlMark(frame: NSRect(x: 18, y: 293, width: 60, height: 60)))
        let heading = NSTextField(labelWithString: incoming ? "收到配对请求" : "与附近的 Mac 配对")
        heading.font = .systemFont(ofSize: 18, weight: .semibold)
        heading.frame = NSRect(x: 87, y: 322, width: 286, height: 25)
        content.addSubview(heading)
        let device = NSTextField(labelWithString: name)
        device.frame = NSRect(x: 87, y: 298, width: 286, height: 20)
        device.lineBreakMode = .byTruncatingMiddle
        device.toolTip = name
        content.addSubview(device)
        let divider = NSBox(frame: NSRect(x: 24, y: 277, width: 348, height: 1))
        divider.boxType = .separator
        content.addSubview(divider)

        instructions.stringValue = "请核对两台 Mac 上的配对码，数字不一致请取消。"
        instructions.frame = NSRect(x: 14, y: 238, width: 368, height: 22)
        instructions.alignment = .center
        content.addSubview(instructions)
        let digits = NSTextField(labelWithString: "\(code.prefix(3))  \(code.suffix(3))")
        digits.font = .monospacedDigitSystemFont(ofSize: 38, weight: .semibold)
        digits.alignment = .center
        digits.frame = NSRect(x: 24, y: 176, width: 348, height: 53)
        digits.setAccessibilityLabel("配对码 " + code.map(String.init).joined(separator: " "))
        content.addSubview(digits)
        let detail = NSTextField(wrappingLabelWithString:
            "配对后，双方可查看亮灭状态并点亮对方屏幕。\n指纹解锁需要另行授权。只亮屏无需密码或辅助功能。")
        detail.frame = NSRect(x: 14, y: 132, width: 368, height: 37)
        detail.alignment = .center
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        content.addSubview(detail)

        lockPermission.state = .off
        lockPermission.isEnabled = supportsLock
        lockPermission.sizeToFit()
        lockPermission.setFrameOrigin(NSPoint(x: floor((396 - lockPermission.frame.width) / 2), y: 96))
        content.addSubview(lockPermission)
        let hint = NSTextField(labelWithString: supportsLock
            ? "锁屏需要本机辅助功能权限，配对后也可在设备菜单开启。"
            : "对方更新唤邻后，可在设备菜单开启锁定权限。")
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        hint.frame = NSRect(x: 12, y: 69, width: 372, height: 20)
        hint.alignment = .center
        lockPermission.setAccessibilityHelp(hint.stringValue)
        content.addSubview(hint)

        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelOperation(_:)))
        cancel.frame = NSRect(x: 19, y: 20, width: 88, height: 34)
        cancel.bezelStyle = .rounded
        content.addSubview(cancel)
        // No Return shortcut. A request may arrive while the user is typing.
        initialFirstResponder = cancel
        confirm.title = "数字一致，确认配对"
        confirm.bezelStyle = .rounded
        confirm.frame = NSRect(x: 198, y: 20, width: 179, height: 34)
        confirm.target = self
        confirm.action = #selector(approve)
        content.addSubview(confirm)
    }

    func present() {
        center()
        if #available(macOS 14, *) { NSApp.activate() }
        else { NSApp.activate(ignoringOtherApps: true) }
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
    }

    @objc private func approve() {
        guard confirm.isEnabled else { return }
        confirm.isEnabled = false
        lockPermission.isEnabled = false
        confirm.title = "本机已确认"
        instructions.stringValue = "等待另一台 Mac 确认配对…"
        onAnswer?(true)
    }

    override func cancelOperation(_ sender: Any?) { close() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "w" {
            close()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    func windowWillClose(_ notification: Notification) {
        let answer = onAnswer
        onAnswer = nil
        answer?(false)
    }

    func dismiss() {
        guard onAnswer != nil else { return }
        onAnswer = nil
        close()
    }
}
