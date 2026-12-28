import AppKit

extension NSWindow {
    /// Prefer the visible app window even when it is on a secondary display.
    /// A closed, minimized or off-Space window must not pull a request off screen.
    func placeForAuthorization(over window: NSWindow?) {
        let parent = window.flatMap { $0.isVisible && !$0.isMiniaturized && $0.isOnActiveSpace && $0.screen != nil ? $0 : nil }
        let screen = parent?.screen ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { center(); return }
        let target = parent?.frame ?? visible
        let x = (target.midX - frame.width / 2).rounded()
        let y = (target.midY - frame.height / 2).rounded()
        setFrameOrigin(NSPoint(x: max(visible.minX, min(x, visible.maxX - frame.width)),
                               y: max(visible.minY, min(y, visible.maxY - frame.height))))
    }
}

/// A peer cannot open a system authentication prompt or steal keyboard focus.
/// Only a local click on Review opens the native approval dialog.
@MainActor
final class AuthorizationPanel: NSPanel, NSWindowDelegate {
    private var answer: ((Bool) -> Void)?

    init(peerName: String, answer: @escaping (Bool) -> Void) {
        self.answer = answer
        super.init(contentRect: NSRect(x: 0, y: 0, width: 406, height: 203),
                   styleMask: [.titled, .closable, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        title = "唤邻授权申请"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        delegate = self
        guard let content = contentView else { return }
        let icon = NSImageView(frame: NSRect(x: 18, y: 114, width: 52, height: 52))
        icon.image = AppIdentity.icon
        icon.setAccessibilityElement(false)
        content.addSubview(icon)
        let name = NSTextField(labelWithString: peerName)
        name.font = .systemFont(ofSize: 16, weight: .semibold)
        name.lineBreakMode = .byTruncatingMiddle
        name.toolTip = peerName
        name.frame = NSRect(x: 82, y: 143, width: 302, height: 23)
        content.addSubview(name)
        let detail = NSTextField(wrappingLabelWithString:
            "想用指纹解锁这台 Mac。请先核对设备。\n审核时会说明辅助功能和登录密码的用途。\n申请 2 分钟内有效，拒绝不影响亮屏。")
        detail.frame = NSRect(x: 82, y: 58, width: 310, height: 77)
        detail.font = .systemFont(ofSize: 13)
        detail.textColor = .secondaryLabelColor
        content.addSubview(detail)
        for (x, title, help, action) in [
            (17, "拒绝", "拒绝 \(peerName) 的自动解锁申请", #selector(decline)),
            (270, "审核申请…", "查看 \(peerName) 的解锁申请和权限说明，不会直接授权", #selector(review))
        ] {
            let button = NSButton(title: title, target: self, action: action)
            button.bezelStyle = .rounded
            button.frame = NSRect(x: x, y: 15, width: 118, height: 34)
            button.setAccessibilityLabel(title + " · " + peerName)
            button.setAccessibilityHelp(help)
            content.addSubview(button)
        }
    }

    func present(over window: NSWindow?) {
        placeForAuthorization(over: window)
        orderFrontRegardless()
    }

    @objc private func decline() { close() }
    @objc private func review() { resolve(true) }
    func windowWillClose(_ notification: Notification) { resolve(false) }
    func dismiss() { answer = nil; orderOut(nil) }
    private func resolve(_ review: Bool) {
        let callback = answer
        dismiss()
        callback?(review)
    }
}
