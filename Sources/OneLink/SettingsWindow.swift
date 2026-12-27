import AppKit
import ServiceManagement
import LinkCore

private class TopDownView: NSView {
    override var isFlipped: Bool { true }

    @discardableResult
    func label(_ text: String, _ rect: NSRect, size: CGFloat = 13, weight: NSFont.Weight = .regular,
               color: NSColor = .labelColor) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.frame = rect
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        addSubview(field)
        return field
    }

    func symbol(_ name: String, _ rect: NSRect, color: NSColor = .secondaryLabelColor) {
        let image = NSImageView(frame: rect)
        image.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        image.imageScaling = .scaleProportionallyUpOrDown
        image.contentTintColor = color
        addSubview(image)
    }

    func divider(y: CGFloat, inset: CGFloat) {
        let line = NSBox(frame: NSRect(x: inset, y: y, width: bounds.width-inset*2, height: 1))
        line.boxType = .separator
        addSubview(line)
    }
}

private final class GroupView: TopDownView {
    override func draw(_ dirtyRect: NSRect) {
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 14, yRadius: 14)
        NSColor.controlBackgroundColor.withAlphaComponent(0.72).setFill()
        outline.fill()
        NSColor.separatorColor.withAlphaComponent(0.20).setStroke()
        outline.lineWidth = 0.7
        outline.stroke()
    }
}

private final class DeviceButton: NSButton {
    var deviceID: UUID?
}

final class SettingsWindow: NSWindowController, NSWindowDelegate {
    let mark = OwlMark(frame: NSRect(x: 17, y: 28, width: 72, height: 72))
    private unowned let app: OneLink
    var onClose: (() -> Void)?
    private let canvas = TopDownView()
    private let pauseSwitch = NSSwitch()
    private let iconSwitch = NSSwitch()
    private let glowSwitch = NSSwitch()
    private let loginItem = LoginItem()
    private let loginSwitch = NSSwitch()
    private let loginHint = NSTextField(labelWithString: "")
    private let loginSettings = NSButton()
    private let cancelLogin = NSButton()
    private let preview = NSButton()
    private let deviceStack = TopDownView()
    private let deviceScroll = NSScrollView()
    private let deviceGroup = GroupView()
    private let preferences = GroupView()
    private let foot = TopDownView()
    private let timing = NSButton()
    private let themePicker = NSSegmentedControl(labels: AppTheme.allCases.map(\.label),
                                                 trackingMode: .selectOne, target: nil, action: nil)
    private let summary = NSTextField(labelWithString: "")
    private let notice = NSTextField(labelWithString: "")
    private let dismissNotice = NSButton()
    private let width: CGFloat = 490
    private let inset: CGFloat = 24
    private var bodyWidth: CGFloat { width - inset*2 }
    private let cellHeight: CGFloat = 102
    private let themeHeight: CGFloat = 52
    private var preferencesHeight: CGFloat { themeHeight + 257 }
    private var footHeight: CGFloat { preferencesHeight + 127 }

    init(app: OneLink) {
        self.app = app
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 490, height: 464),
                              styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.delegate = self
        window.title = "唤邻设置"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.contentView = canvas
        build()
        refreshLoginItem()
        refresh()
        window.center()
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        guard let window else { return }
        refreshLoginItem()
        refresh()
        if window.isMiniaturized { window.deminiaturize(nil) }
        if #available(macOS 14, *) { NSApp.activate() }
        else { NSApp.activate(ignoringOtherApps: true) }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    func windowDidBecomeKey(_ notification: Notification) { refreshLoginItem() }
    func windowDidChangeScreen(_ notification: Notification) { updateDevices() }

    func windowWillClose(_ notification: Notification) { onClose?() }

    private func build() {
        canvas.addSubview(mark)
        canvas.label("唤邻", NSRect(x: 96, y: 37, width: 56, height: 32), size: 22, weight: .semibold)
        canvas.label("OneLink", NSRect(x: 150, y: 44, width: 86, height: 23), size: 15, weight: .medium,
                     color: .secondaryLabelColor)
        summary.frame = NSRect(x: 97, y: 70, width: 244, height: 20)
        summary.font = .systemFont(ofSize: 12)
        summary.textColor = .secondaryLabelColor
        canvas.addSubview(summary)
        canvas.label("边缘唤醒", NSRect(x: 347, y: 54, width: 68, height: 24), weight: .medium)
        addSwitch(pauseSwitch, in: canvas, x: 422, y: 52, title: "边缘唤醒", action: #selector(changeMonitoring))
        canvas.label("我的设备", NSRect(x: inset+3, y: 123, width: 200, height: 22), weight: .semibold)
        let add = button("添加 Mac", NSRect(x: 365, y: 115, width: 105, height: 32),
                         symbol: "plus", action: #selector(addDevice(_:)))
        canvas.addSubview(add)
        canvas.addSubview(deviceGroup)
        deviceGroup.addSubview(deviceScroll)
        deviceScroll.drawsBackground = false
        deviceScroll.hasVerticalScroller = true
        deviceScroll.autohidesScrollers = true
        deviceScroll.scrollerStyle = .overlay
        deviceScroll.documentView = deviceStack
        canvas.addSubview(foot)

        foot.label("偏好设置", NSRect(x: 3, y: 0, width: 180, height: 22), weight: .semibold)
        let updates = NSButton(title: "软件更新", target: self, action: #selector(showUpdates(_:)))
        updates.frame = NSRect(x: bodyWidth - 95, y: -3, width: 95, height: 28)
        updates.isBordered = false
        updates.font = .systemFont(ofSize: 12, weight: .medium)
        updates.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        updates.imagePosition = .imageTrailing
        updates.contentTintColor = .controlAccentColor
        updates.toolTip = "查看版本、检查更新或设置自动更新"
        foot.addSubview(updates)
        preferences.frame = NSRect(x: 0, y: 31, width: bodyWidth, height: preferencesHeight)
        foot.addSubview(preferences)
        preferences.symbol("circle.lefthalf.filled", NSRect(x: 16, y: 16, width: 20, height: 20))
        preferences.label("主题", NSRect(x: 48, y: 16, width: 125, height: 22), weight: .medium)
        themePicker.segmentStyle = .rounded
        themePicker.setAccessibilityLabel("主题")
        themePicker.target = self
        themePicker.action = #selector(changeTheme)
        for (index, theme) in AppTheme.allCases.enumerated() {
            themePicker.setWidth(theme == .system ? 86 : 63, forSegment: index)
        }
        themePicker.sizeToFit()
        themePicker.setFrameOrigin(NSPoint(x: bodyWidth - 14 - themePicker.frame.width,
                                          y: floor((themeHeight - themePicker.frame.height) / 2)))
        preferences.addSubview(themePicker)
        preferences.divider(y: themeHeight, inset: 16)

        let controls = TopDownView(frame: NSRect(x: 0, y: themeHeight, width: bodyWidth,
                                                height: preferencesHeight - themeHeight))
        preferences.addSubview(controls)
        controls.symbol("timer", NSRect(x: 16, y: 18, width: 20, height: 20))
        controls.label("停留时间", NSRect(x: 48, y: 18, width: 210, height: 23), weight: .medium)
        timing.frame = NSRect(x: 314, y: 12, width: 118, height: 33)
        timing.bezelStyle = .rounded
        timing.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        timing.imagePosition = .imageTrailing
        timing.target = self
        timing.action = #selector(changeDwell(_:))
        timing.setAccessibilityLabel("停留时间")
        controls.addSubview(timing)
        controls.divider(y: 56, inset: 16)
        controls.symbol("sparkles", NSRect(x: 16, y: 74, width: 20, height: 20))
        controls.label("边缘光效", NSRect(x: 48, y: 74, width: 180, height: 22), weight: .medium)
        preview.frame = NSRect(x: 294, y: 70, width: 75, height: 28)
        preview.title = "预览"
        preview.image = NSImage(systemSymbolName: "play.circle", accessibilityDescription: nil)
        preview.imagePosition = .imageLeading
        preview.isBordered = false
        preview.font = .systemFont(ofSize: 12, weight: .medium)
        preview.contentTintColor = .controlAccentColor
        preview.toolTip = "在当前屏幕预览光效，不会唤醒设备"
        preview.setAccessibilityLabel("预览边缘光效")
        preview.target = self
        preview.action = #selector(previewGlow)
        controls.addSubview(preview)
        addSwitch(glowSwitch, in: controls, x: 383, y: 72, title: "边缘光效", action: #selector(changeGlow))
        controls.divider(y: 112, inset: 16)
        controls.symbol("menubar.rectangle", NSRect(x: 16, y: 130, width: 20, height: 19))
        controls.label("在菜单栏显示图标", NSRect(x: 48, y: 129, width: 265, height: 22), weight: .medium)
        controls.label("隐藏后，重新打开“唤邻”即可回到这里。", NSRect(x: 48, y: 154, width: 365, height: 20),
                          size: 12, color: .secondaryLabelColor)
        addSwitch(iconSwitch, in: controls, x: 383, y: 136, title: "在菜单栏显示图标", action: #selector(changeVisibility))
        controls.divider(y: 184, inset: 16)
        controls.symbol("power.circle", NSRect(x: 16, y: 200, width: 20, height: 20))
        controls.label("登录时自动启动", NSRect(x: 48, y: 199, width: 205, height: 22), weight: .medium)
        loginHint.frame = NSRect(x: 48, y: 223, width: 324, height: 20)
        loginHint.font = .systemFont(ofSize: 12)
        loginHint.lineBreakMode = .byTruncatingTail
        controls.addSubview(loginHint)
        addSwitch(loginSwitch, in: controls, x: 383, y: 208, title: "登录时自动启动", action: #selector(changeLogin))
        loginSettings.title = "前往设置…"
        loginSettings.bezelStyle = .rounded
        loginSettings.frame = NSRect(x: 339, y: 202, width: 98, height: 33)
        loginSettings.target = self
        loginSettings.action = #selector(openLoginSettings)
        controls.addSubview(loginSettings)
        cancelLogin.title = "取消"
        cancelLogin.setAccessibilityLabel("取消登录项注册")
        cancelLogin.frame = NSRect(x: 281, y: 202, width: 58, height: 33)
        cancelLogin.bezelStyle = .rounded
        cancelLogin.target = self
        cancelLogin.action = #selector(removeLoginItem)
        controls.addSubview(cancelLogin)
        notice.frame = NSRect(x: 3, y: preferencesHeight+40, width: bodyWidth-34, height: 20)
        notice.lineBreakMode = .byTruncatingTail
        notice.font = .systemFont(ofSize: 12)
        notice.textColor = .secondaryLabelColor
        foot.addSubview(notice)
        dismissNotice.frame = NSRect(x: bodyWidth-26, y: preferencesHeight+36, width: 26, height: 24)
        dismissNotice.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "关闭提示")
        dismissNotice.imagePosition = .imageOnly
        dismissNotice.isBordered = false
        dismissNotice.contentTintColor = .secondaryLabelColor
        dismissNotice.toolTip = "关闭提示"
        dismissNotice.setAccessibilityLabel("关闭提示")
        dismissNotice.target = self
        dismissNotice.action = #selector(clearNotice)
        foot.addSubview(dismissNotice)
        let quit = button("退出唤邻", NSRect(x: -5, y: preferencesHeight+76, width: 94, height: 33), action: #selector(quitApp))
        foot.addSubview(quit)
        let done = button("完成", NSRect(x: 353, y: preferencesHeight+76, width: 94, height: 33), action: #selector(done))
        done.keyEquivalent = "\r"
        foot.addSubview(done)
        let help = NSButton(title: "", target: app, action: #selector(OneLink.showInstructions))
        help.bezelStyle = .helpButton
        help.toolTip = "使用说明"
        help.setAccessibilityLabel("使用说明")
        help.sizeToFit()
        help.setFrameOrigin(NSPoint(x: 342 - help.frame.width,
                                    y: floor(done.frame.midY - help.frame.height / 2)))
        foot.addSubview(help)
    }

    private func refreshLoginItem() {
        let status = loginItem.status
        let pending = status == .requiresApproval
        loginSwitch.state = status == .enabled ? .on : .off
        loginSwitch.isEnabled = status == .enabled || status == .notRegistered || status == .notFound
        loginSwitch.isHidden = pending
        loginSettings.isHidden = !pending
        cancelLogin.isHidden = !pending
        loginHint.textColor = .secondaryLabelColor
        switch status {
        case .notFound, .notRegistered, .enabled:
            loginHint.stringValue = "登录 Mac 后在后台运行，不打开设置窗口。"
        case .requiresApproval:
            loginHint.stringValue = "请在系统设置的“登录项”中允许。"
            loginHint.textColor = .systemOrange
        default:
            loginHint.stringValue = "无法读取登录项，请从“应用程序”打开唤邻。"
        }
        loginSwitch.toolTip = loginHint.stringValue
    }

    private func setLoginEnabled(_ enabled: Bool) {
        defer { refreshLoginItem() }
        do {
            try loginItem.setEnabled(enabled)
        } catch {
            let status = loginItem.status
            if enabled && (status == .requiresApproval || status == .enabled) { return }
            if !enabled && (status == .notRegistered || status == .notFound) { return }
            app.alert("无法更改登录项", error.localizedDescription)
        }
    }

    @objc private func changeLogin() { setLoginEnabled(loginSwitch.state == .on) }
    @objc private func removeLoginItem() { setLoginEnabled(false) }
    @objc private func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }

    private func addSwitch(_ control: NSSwitch, in parent: NSView, x: CGFloat, y: CGFloat,
                           title: String, action: Selector) {
        control.sizeToFit()
        control.setFrameOrigin(NSPoint(x: x, y: y))
        control.setAccessibilityLabel(title)
        control.target = self
        control.action = action
        parent.addSubview(control)
    }

    private func button(_ title: String, _ rect: NSRect, symbol: String? = nil,
                        action: Selector, device: Neighbor? = nil) -> DeviceButton {
        let button = DeviceButton(title: title, target: self, action: action)
        button.deviceID = device?.id
        button.bezelStyle = .rounded
        button.frame = rect
        if let symbol {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        }
        return button
    }

    func refresh() {
        themePicker.selectedSegment = AppTheme.allCases.firstIndex(of: app.theme) ?? 0
        pauseSwitch.state = app.paused ? .off : .on
        glowSwitch.state = app.showsGlow ? .on : .off
        preview.isEnabled = app.showsGlow
        iconSwitch.state = app.showsIcon ? .on : .off
        timing.title = "\(app.dwellTime.text) 秒"
        timing.setAccessibilityValue(timing.title)
        summary.stringValue = app.paused ? "已暂停自动唤醒" : "鼠标停在屏幕边缘，唤醒附近的 Mac"
        let issue = app.message ?? app.networkIssue
        notice.stringValue = issue ?? (app.paused ? "自动唤醒已暂停，仍可手动唤醒。" : "关闭窗口后，唤邻会继续在后台运行。")
        notice.textColor = issue == nil ? .secondaryLabelColor : .systemOrange
        notice.toolTip = issue
        dismissNotice.isHidden = app.message == nil
        updateDevices()
    }

    func updateDevices() {
        let count = max(1, app.devices.count)
        let fixedHeight = 155 + 24 + footHeight
        let available = (window?.screen ?? NSScreen.main)?.visibleFrame.height ?? 900
        let rows = available >= fixedHeight + 2*cellHeight ? 2 : 1
        let height = CGFloat(min(rows, count)) * cellHeight
        let fullHeight = fixedHeight + height
        let newHeight = min(available, fullHeight)
        // Keep the bottom actions reachable on small or scaled displays.
        if let window, newHeight < fullHeight {
            if window.contentView === canvas {
                let scroll = NSScrollView()
                scroll.drawsBackground = false
                scroll.hasVerticalScroller = true
                scroll.scrollerStyle = .overlay
                scroll.autohidesScrollers = true
                window.contentView = scroll
                scroll.documentView = canvas
            }
            canvas.setFrameSize(NSSize(width: width, height: fullHeight))
        } else if let window, window.contentView !== canvas {
            window.contentView = canvas
        }
        if let window, window.frame.height != newHeight {
            var frame = window.frame
            frame.origin.y += frame.height - newHeight
            frame.size.height = newHeight
            window.setFrame(window.constrainFrameRect(frame, to: window.screen), display: true)
        }
        deviceGroup.frame = NSRect(x: inset, y: 155, width: bodyWidth, height: height)
        deviceScroll.frame = deviceGroup.bounds.insetBy(dx: 1, dy: 1)
        deviceStack.frame = NSRect(x: 0, y: 0, width: bodyWidth-2, height: CGFloat(count) * cellHeight-2)
        foot.frame = NSRect(x: inset, y: 155 + height + 24, width: bodyWidth, height: footHeight)
        deviceStack.subviews.forEach { $0.removeFromSuperview() }
        if app.devices.isEmpty {
            let found = !app.nearby.isEmpty
            deviceStack.symbol("display.2", NSRect(x: 16, y: 35, width: 32, height: 30))
            deviceStack.label(found ? "发现 \(app.nearby.count) 台附近的 Mac" : "添加第一台 Mac",
                              NSRect(x: 62, y: 26, width: 350, height: 23), size: 14, weight: .medium)
            let hint = found ? "点“添加 Mac”选择设备，再核对两台 Mac 上的配对码。" : "在同一局域网的另一台 Mac 上打开唤邻，允许访问本地网络。"
            deviceStack.label(hint, NSRect(x: 62, y: 52, width: 365, height: 22),
                              size: 12, color: .secondaryLabelColor)
        }
        for (index, device) in app.devices.enumerated() {
            let base = CGFloat(index) * cellHeight
            if index > 0 { deviceStack.divider(y: base, inset: 16) }
            let link = device.positions(in: app.layout).first
            let connected = app.isConnected(device)
            deviceStack.symbol("desktopcomputer", NSRect(x: 15, y: base+34, width: 33, height: 31),
                               color: connected ? .systemTeal : .secondaryLabelColor)
            let title = deviceStack.label(device.name, NSRect(x: 61, y: base+13, width: 227, height: 23),
                                          size: 14, weight: .semibold)
            title.toolTip = device.name
            let summary = deviceStack.label(app.linkSummary(device),
                NSRect(x: 61, y: base+39, width: 229, height: 20), size: 12, color: .secondaryLabelColor)
            summary.toolTip = summary.stringValue
            let choose = EdgeChoiceButton(device: device, detected: link?.edge, origin: CGPoint(x: 61, y: base+59),
                                          target: self, action: #selector(changeDirection(_:)))
            choose.isEnabled = !app.busy.contains(device.id)
            choose.alphaValue = choose.isEnabled ? 1 : 0.55
            deviceStack.addSubview(choose)
            let x = choose.frame.maxX + 10
            let status = app.latest[device.id] ?? (connected ? "已配对" : "等待连接")
            let state = deviceStack.label(status, NSRect(x: x, y: base+64, width: 293-x, height: 21),
                                          size: 12, color: .secondaryLabelColor)
            state.toolTip = status
            let wake = button("立即唤醒", NSRect(x: 290, y: base+34, width: 109, height: 33),
                              action: #selector(wakeNow(_:)), device: device)
            wake.isEnabled = !app.busy.contains(device.id)
            deviceStack.addSubview(wake)
            let more = button("", NSRect(x: 400, y: base+34, width: 34, height: 33),
                              symbol: "ellipsis.circle", action: #selector(editDevice(_:)), device: device)
            more.isBordered = false
            more.setAccessibilityLabel(device.name + "的更多操作")
            more.toolTip = "检查屏幕状态、管理唤醒权限，或取消配对"
            deviceStack.addSubview(more)
        }
    }

    private func showMenu(_ sender: NSButton, _ configure: (NSMenu) -> Void) {
        let pop = NSMenu()
        pop.appearance = NSApp.appearance
        pop.autoenablesItems = false
        configure(pop)
        app.menuVisible = true
        defer { app.menuVisible = false }
        pop.popUp(positioning: nil, at: NSPoint(x: 2, y: -3), in: sender)
    }

    private func device(_ sender: DeviceButton) -> Neighbor? {
        app.devices.first { $0.id == sender.deviceID }
    }

    @objc private func changeTheme() {
        let index = themePicker.selectedSegment
        guard AppTheme.allCases.indices.contains(index) else { return }
        app.setTheme(AppTheme.allCases[index])
    }
    @objc private func changeMonitoring() { app.setPaused(pauseSwitch.state == .off) }
    @objc private func changeGlow() { app.setGlowVisible(glowSwitch.state == .on) }
    @objc private func previewGlow() {
        if let screen = window?.screen { app.previewGlow(on: screen) }
    }
    @objc private func changeVisibility() { app.setIconVisible(iconSwitch.state == .on) }
    @objc private func changeDwell(_ sender: NSButton) { showMenu(sender, app.configureTiming) }
    @objc private func showUpdates(_ sender: NSButton) { showMenu(sender, app.configureUpdates) }
    @objc private func addDevice(_ sender: NSButton) { showMenu(sender, app.configureNearby) }
    @objc private func changeDirection(_ sender: EdgeChoiceButton) {
        guard let d = app.devices.first(where: { $0.id == sender.deviceID }) else { return }
        sender.menuOpen = true
        defer { sender.menuOpen = false }
        showMenu(sender) { app.configureDirections($0, d) }
    }
    @objc private func editDevice(_ sender: DeviceButton) {
        guard let d = device(sender) else { return }
        showMenu(sender) { app.configureDevice($0, d) }
    }
    @objc private func wakeNow(_ sender: DeviceButton) {
        if let d = device(sender) { app.connect(d, mode: .manual) }
    }
    @objc private func clearNotice() { app.notices.clear() }
    @objc private func done() { window?.performClose(nil) }
    @objc private func quitApp() { NSApp.terminate(nil) }
}
