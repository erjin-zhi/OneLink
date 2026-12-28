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
        image.setAccessibilityElement(false)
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
    var touchControl: TouchControl?
}

final class SettingsWindow: NSWindowController, NSWindowDelegate {
    enum Page: Int { case devices, settings }
    private(set) var page = Page.devices
    private let pages = NSSegmentedControl(labels: ["主界面", "设置"], trackingMode: .selectOne,
                                           target: nil, action: nil)
    private let home = TopDownView()
    private let iconPicker = NSSegmentedControl(labels: MenuIconStyle.allCases.map(\.label),
                                                trackingMode: .selectOne, target: nil, action: nil)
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
    private let preferences = TopDownView()
    private let foot = TopDownView()
    private let actions = TopDownView()
    private let timing = NSButton()
    private let themePicker = NSSegmentedControl(labels: AppTheme.allCases.map(\.label),
                                                 trackingMode: .selectOne, target: nil, action: nil)
    private let summary = NSTextField(labelWithString: "")
    private let notice = NSTextField(wrappingLabelWithString: "")
    private let dismissNotice = NSButton()
    private let width: CGFloat = 536
    private let inset: CGFloat = 24
    private var bodyWidth: CGFloat { width - inset*2 }
    private let cellHeight: CGFloat = 108
    private let bodyY: CGFloat = 110
    private let listY: CGFloat = 42
    private let preferencesHeight: CGFloat = 426

    init(app: OneLink) {
        self.app = app
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 464),
                              styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.delegate = self
        window.title = "唤邻主界面"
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

    func present(_ page: Page) {
        guard let window else { return }
        select(page)
        if window.isMiniaturized { window.deminiaturize(nil) }
        if #available(macOS 14, *) { NSApp.activate() }
        else { NSApp.activate(ignoringOtherApps: true) }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        refreshLoginItem()
        refresh()
    }
    func windowDidChangeScreen(_ notification: Notification) { updateDevices() }

    func windowWillClose(_ notification: Notification) { onClose?() }

    func select(_ next: Page) {
        if next != page {
            window?.makeFirstResponder(nil)
            page = next
            (window?.contentView as? NSScrollView)?.contentView.scroll(to: .zero)
        }
        if next == .settings { refreshLoginItem() }
        refresh()
    }

    @objc private func changePage() {
        if let page = Page(rawValue: pages.selectedSegment) { select(page) }
    }

    private func build() {
        canvas.addSubview(mark)
        canvas.label("唤邻", NSRect(x: 96, y: 37, width: 56, height: 32), size: 22, weight: .semibold)
        canvas.label("OneLink", NSRect(x: 150, y: 44, width: 86, height: 23), size: 15, weight: .medium,
                     color: .secondaryLabelColor)
        summary.frame = NSRect(x: 97, y: 70, width: 224, height: 20)
        summary.font = .systemFont(ofSize: 12)
        summary.textColor = .secondaryLabelColor
        canvas.addSubview(summary)
        pages.segmentStyle = .rounded
        pages.setAccessibilityLabel("页面")
        pages.target = self
        pages.action = #selector(changePage)
        pages.setWidth(94, forSegment: 0)
        pages.setWidth(76, forSegment: 1)
        pages.setImage(NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil), forSegment: 0)
        pages.setImage(NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil), forSegment: 1)
        pages.sizeToFit()
        pages.setFrameOrigin(NSPoint(x: width - inset - pages.frame.width, y: floor(65 - pages.frame.height/2)))
        canvas.addSubview(pages)

        canvas.addSubview(home)
        home.label("我的设备", NSRect(x: 3, y: 9, width: 200, height: 22), weight: .semibold)
        home.addSubview(button("添加 Mac", NSRect(x: bodyWidth - 104, y: 1, width: 104, height: 32),
                               symbol: "plus", action: #selector(addDevice(_:))))
        home.addSubview(deviceGroup)
        deviceGroup.addSubview(deviceScroll)
        deviceScroll.drawsBackground = false
        deviceScroll.hasVerticalScroller = true
        deviceScroll.autohidesScrollers = true
        deviceScroll.scrollerStyle = .overlay
        deviceScroll.documentView = deviceStack
        buildPreferences()
        buildFooter()
    }

    private func buildPreferences() {
        preferences.frame = NSRect(x: inset, y: bodyY, width: bodyWidth, height: preferencesHeight)
        canvas.addSubview(preferences)
        let appearance = GroupView(frame: NSRect(x: 0, y: 0, width: bodyWidth, height: 172))
        let behavior = GroupView(frame: NSRect(x: 0, y: 184, width: bodyWidth, height: 158))
        let startup = GroupView(frame: NSRect(x: 0, y: 354, width: bodyWidth, height: 72))
        [appearance, behavior, startup].forEach { preferences.addSubview($0) }

        func row(_ parent: GroupView, _ symbol: String, _ title: String, _ y: CGFloat) {
            parent.symbol(symbol, NSRect(x: 16, y: y, width: 20, height: 20))
            parent.label(title, NSRect(x: 48, y: y, width: 180, height: 22), weight: .medium)
        }
        func picker(_ control: NSSegmentedControl, title: String, action: Selector, y: CGFloat) {
            control.segmentStyle = .rounded
            control.setAccessibilityLabel(title)
            control.target = self
            control.action = action
            control.sizeToFit()
            control.setFrameOrigin(NSPoint(x: bodyWidth - 14 - control.frame.width, y: floor(y - control.frame.height/2)))
            appearance.addSubview(control)
        }
        row(appearance, "circle.lefthalf.filled", "主题", 16)
        for (index, theme) in AppTheme.allCases.enumerated() {
            themePicker.setWidth(theme == .system ? 90 : 66, forSegment: index)
        }
        picker(themePicker, title: "主题", action: #selector(changeTheme), y: 26)
        appearance.divider(y: 52, inset: 16)
        row(appearance, "menubar.rectangle", "菜单栏图标", 68)
        for (index, style) in MenuIconStyle.allCases.enumerated() {
            iconPicker.setImage(style.preview, forSegment: index)
            iconPicker.setWidth(111, forSegment: index)
        }
        picker(iconPicker, title: "菜单栏图标", action: #selector(changeIconStyle), y: 78)
        appearance.divider(y: 104, inset: 16)
        row(appearance, "eye", "在菜单栏显示图标", 118)
        appearance.label("隐藏后，重新打开唤邻，点“设置”即可恢复。",
                         NSRect(x: 48, y: 141, width: bodyWidth - 125, height: 20),
                         size: 12, color: .secondaryLabelColor)
        addSwitch(iconSwitch, in: appearance, y: 138, title: "在菜单栏显示图标", action: #selector(changeVisibility))

        row(behavior, "rectangle.righthalf.inset.filled", "边缘唤醒", 16)
        addSwitch(pauseSwitch, in: behavior, y: 26, title: "边缘唤醒", action: #selector(changeMonitoring))
        behavior.divider(y: 52, inset: 16)
        row(behavior, "timer", "停留时间", 68)
        timing.frame = NSRect(x: bodyWidth - 133, y: 61, width: 119, height: 33)
        timing.bezelStyle = .rounded
        timing.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        timing.imagePosition = .imageTrailing
        timing.target = self
        timing.action = #selector(changeDwell(_:))
        timing.setAccessibilityLabel("停留时间")
        behavior.addSubview(timing)
        behavior.divider(y: 104, inset: 16)
        row(behavior, "sparkles", "边缘光效", 121)
        preview.frame = NSRect(x: bodyWidth - 155, y: 117, width: 75, height: 28)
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
        behavior.addSubview(preview)
        addSwitch(glowSwitch, in: behavior, y: 131, title: "边缘光效", action: #selector(changeGlow))

        row(startup, "power.circle", "登录时自动启动", 14)
        loginHint.frame = NSRect(x: 48, y: 38, width: bodyWidth - 130, height: 20)
        loginHint.font = .systemFont(ofSize: 12)
        loginHint.lineBreakMode = .byTruncatingTail
        startup.addSubview(loginHint)
        addSwitch(loginSwitch, in: startup, y: 36, title: "登录时自动启动", action: #selector(changeLogin))
        loginSettings.title = "前往设置…"
        loginSettings.bezelStyle = .rounded
        loginSettings.frame = NSRect(x: bodyWidth - 117, y: 19, width: 103, height: 33)
        loginSettings.target = self
        loginSettings.action = #selector(openLoginSettings)
        startup.addSubview(loginSettings)
        cancelLogin.title = "取消"
        cancelLogin.setAccessibilityLabel("取消登录项注册")
        cancelLogin.frame = NSRect(x: bodyWidth - 183, y: 19, width: 60, height: 33)
        cancelLogin.bezelStyle = .rounded
        cancelLogin.target = self
        cancelLogin.action = #selector(removeLoginItem)
        startup.addSubview(cancelLogin)
    }

    private func buildFooter() {
        canvas.addSubview(foot)
        notice.font = .systemFont(ofSize: 12)
        notice.preferredMaxLayoutWidth = bodyWidth - 40
        foot.addSubview(notice)
        dismissNotice.title = ""
        dismissNotice.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "关闭提示")
        dismissNotice.imagePosition = .imageOnly
        dismissNotice.isBordered = false
        dismissNotice.contentTintColor = .secondaryLabelColor
        dismissNotice.toolTip = "关闭提示"
        dismissNotice.setAccessibilityLabel("关闭提示")
        dismissNotice.target = self
        dismissNotice.action = #selector(clearNotice)
        foot.addSubview(dismissNotice)
        actions.setFrameSize(NSSize(width: bodyWidth, height: 34))
        foot.addSubview(actions)
        actions.addSubview(button("退出唤邻", NSRect(x: 0, y: 0, width: 94, height: 33), action: #selector(quitApp)))
        let updates = button("软件更新", NSRect(x: 110, y: 0, width: 119, height: 33),
                             symbol: "arrow.triangle.2.circlepath", action: #selector(showUpdates(_:)))
        updates.toolTip = "查看版本、检查更新或设置自动更新"
        actions.addSubview(updates)
        let catalog = button("更多应用", NSRect(x: 240, y: 0, width: 109, height: 33),
                             symbol: "arrow.up.right.square", action: #selector(showCatalog))
        catalog.toolTip = "在浏览器中查看所有应用的介绍、下载和源代码"
        catalog.setAccessibilityHelp(catalog.toolTip)
        actions.addSubview(catalog)
        let done = button("完成", NSRect(x: bodyWidth - 94, y: 0, width: 94, height: 33), action: #selector(done))
        done.keyEquivalent = "\r"
        actions.addSubview(done)
        let help = NSButton(title: "", target: app, action: #selector(OneLink.showInstructions))
        help.bezelStyle = .helpButton
        help.toolTip = "使用说明"
        help.setAccessibilityLabel("使用说明")
        help.sizeToFit()
        help.setFrameOrigin(NSPoint(x: done.frame.minX - 12 - help.frame.width,
                                    y: floor(done.frame.midY - help.frame.height / 2)))
        actions.addSubview(help)
    }

    private func refreshLoginItem() {
        let status = loginItem.status
        let pending = status == .requiresApproval
        loginSwitch.state = status == .enabled ? .on : .off
        loginSwitch.isEnabled = status == .enabled || status == .notRegistered || status == .notFound
        loginSwitch.isHidden = pending
        loginHint.frame.size.width = bodyWidth - (pending ? 245 : 130)
        loginSettings.isHidden = !pending
        cancelLogin.isHidden = !pending
        loginHint.textColor = .secondaryLabelColor
        switch status {
        case .notFound, .notRegistered, .enabled:
            loginHint.stringValue = "登录 Mac 后在后台运行，不打开主界面。"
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

    private func addSwitch(_ control: NSSwitch, in parent: NSView, y: CGFloat,
                           title: String, action: Selector) {
        control.sizeToFit()
        control.setFrameOrigin(NSPoint(x: bodyWidth - 16 - control.frame.width, y: floor(y - control.frame.height/2)))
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
        if !title.isEmpty {
            button.setAccessibilityLabel(title)
        }
        return button
    }

    func refresh() {
        home.isHidden = page != .devices
        preferences.isHidden = page != .settings
        window?.title = page == .devices ? "唤邻主界面" : "唤邻设置"
        pages.selectedSegment = page.rawValue
        iconPicker.selectedSegment = MenuIconStyle.allCases.firstIndex(of: app.menuIconStyle) ?? 0
        themePicker.selectedSegment = AppTheme.allCases.firstIndex(of: app.theme) ?? 0
        pauseSwitch.state = app.paused ? .off : .on
        glowSwitch.state = app.showsGlow ? .on : .off
        preview.isEnabled = app.showsGlow
        iconSwitch.state = app.showsIcon ? .on : .off
        timing.title = "\(app.dwellTime.text) 秒"
        timing.setAccessibilityLabel("停留时间 · \(timing.title)")
        timing.setAccessibilityValue(timing.title)
        updateDevices()
    }

    private func updateNotice() -> CGFloat {
        let issue = app.message ?? app.networkIssue
        let applying = app.devices.first { app.touch.isRequesting($0.id) }
        let incoming = app.devices.first { app.touch.hasIncoming($0.id) }
        let hint: String
        if page == .devices, let applying {
            hint = "请在 2 分钟内到「\(app.displayName(for: applying))」打开唤邻，点“审核申请”。辅助功能和登录密码都在那台 Mac 上设置。本机可随时点“取消申请”。"
        } else if page == .devices, let incoming {
            hint = "「\(app.displayName(for: incoming))」申请解锁这台 Mac。请核对设备后点“审核申请”查看所需权限。拒绝不影响亮屏。"
        } else if let issue {
            hint = issue
        } else if app.paused {
            hint = "边缘唤醒已暂停，仍可手动唤醒。"
        } else if page == .devices && app.devices.contains(where: { app.primaryControl($0) == .apply }) {
            hint = "只需亮屏可直接唤醒。想用本机指纹解锁另一台 Mac，请先申请授权。"
        } else {
            hint = "关闭窗口后，唤邻会继续在后台运行。"
        }
        let pending = page == .devices && (applying != nil || incoming != nil)
        notice.stringValue = hint
        notice.textColor = pending || issue == nil ? .secondaryLabelColor : .labelColor
        notice.toolTip = hint
        dismissNotice.isHidden = pending || app.message == nil
        let w = bodyWidth - (dismissNotice.isHidden ? 6 : 36)
        notice.preferredMaxLayoutWidth = w - 4
        let h = max(20, ceil(notice.intrinsicContentSize.height) + 2)
        notice.frame = NSRect(x: 3, y: 2, width: w, height: h)
        dismissNotice.frame = NSRect(x: bodyWidth - 26, y: 0, width: 26, height: 24)
        actions.setFrameOrigin(NSPoint(x: 0, y: h + 15))
        return actions.frame.maxY
    }

    func updateDevices() {
        let count = max(1, app.devices.count)
        let connected = app.devices.filter(app.isConnected).count
        let edge = app.paused ? "边缘唤醒已暂停" : "边缘唤醒已开启"
        summary.stringValue = page == .settings ? "外观、唤醒与启动选项" :
            app.devices.isEmpty ? "添加附近的 Mac，开始使用" : "已连接 \(connected) / \(count) 台 · \(edge)"
        let footerHeight = updateNotice()
        let fixedHeight = bodyY + listY + 16 + footerHeight + 18
        let available = (window?.screen ?? NSScreen.main)?.visibleFrame.height ?? 900
        let rows = max(1, min(3, Int((available - fixedHeight) / cellHeight)))
        let height = CGFloat(min(rows, count)) * cellHeight
        let contentHeight = page == .devices ? listY + height : preferencesHeight
        let fullHeight = bodyY + contentHeight + 16 + footerHeight + 18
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
        } else if let window, window.contentView !== canvas {
            (window.contentView as? NSScrollView)?.documentView = nil
            window.contentView = canvas
        }
        if let window, window.frame.height != newHeight {
            var frame = window.frame
            frame.origin.y += frame.height - newHeight
            frame.size.height = newHeight
            window.setFrame(window.constrainFrameRect(frame, to: window.screen), display: true)
        }
        canvas.setFrameSize(NSSize(width: width, height: fullHeight))
        foot.frame = NSRect(x: inset, y: bodyY + contentHeight + 16, width: bodyWidth, height: footerHeight)
        guard page == .devices else { return }
        home.frame = NSRect(x: inset, y: bodyY, width: bodyWidth, height: contentHeight)
        deviceGroup.frame = NSRect(x: 0, y: listY, width: bodyWidth, height: height)
        deviceScroll.frame = deviceGroup.bounds.insetBy(dx: 1, dy: 1)
        deviceStack.frame = NSRect(x: 0, y: 0, width: bodyWidth-2, height: CGFloat(count) * cellHeight-2)
        deviceStack.subviews.forEach { $0.removeFromSuperview() }
        if app.devices.isEmpty {
            let found = !app.nearby.isEmpty
            deviceStack.symbol("display.2", NSRect(x: 16, y: 35, width: 32, height: 30))
            deviceStack.label(found ? "发现 \(app.nearby.count) 台附近的 Mac" : "添加第一台 Mac",
                              NSRect(x: 62, y: 26, width: 350, height: 23), size: 14, weight: .medium)
            let hint = found ? "点“添加 Mac”选择设备，再核对两台 Mac 上的配对码。" : "在同一局域网的另一台 Mac 上打开唤邻，允许访问本地网络。"
            deviceStack.label(hint, NSRect(x: 62, y: 52, width: bodyWidth - 80, height: 22),
                              size: 12, color: .secondaryLabelColor)
        }
        let shortcuts = WakeShortcut.items(for: app.devices)
        for (index, device) in app.devices.enumerated() {
            let base = CGFloat(index) * cellHeight
            if index > 0 { deviceStack.divider(y: base, inset: 16) }
            let link = device.positions(in: app.layout).first
            let connected = app.isConnected(device)
            deviceStack.symbol("desktopcomputer", NSRect(x: 15, y: base+34, width: 33, height: 31),
                               color: connected ? .systemTeal : .secondaryLabelColor)
            let title = deviceStack.label(shortcuts[index].name, NSRect(x: 61, y: base+14, width: 250, height: 23),
                                          size: 14, weight: .semibold)
            let name = shortcuts[index].fullName
            title.toolTip = name
            title.setAccessibilityLabel(name)
            title.lineBreakMode = .byTruncatingMiddle
            let summary = deviceStack.label(app.linkSummary(device),
                NSRect(x: 61, y: base+40, width: 250, height: 20), size: 12, color: .secondaryLabelColor)
            summary.toolTip = summary.stringValue
            let choose = EdgeChoiceButton(device: device, detected: link?.edge, origin: CGPoint(x: 61, y: base+63),
                                          target: self, action: #selector(changeDirection(_:)))
            choose.isEnabled = !app.busy.contains(device.id)
            choose.alphaValue = choose.isEnabled ? 1 : 0.55
            deviceStack.addSubview(choose)
            let x = choose.frame.maxX + 10
            let pending = app.touch.status(device.id)
            let status = pending ?? app.latest[device.id] ?? (connected ? "已配对" : "等待连接")
            let state = deviceStack.label(status, NSRect(x: x, y: base+68, width: 316-x, height: 21),
                                          size: 12, weight: pending == nil ? .regular : .medium,
                                          color: pending == nil ? .secondaryLabelColor : .controlAccentColor)
            state.toolTip = status
            let wakeInfo = app.manualWakeLabel(device)
            let wake = button(wakeInfo.title, NSRect(x: 320, y: base+15, width: 117, height: 33),
                              symbol: wakeInfo.symbol, action: #selector(wakeNow(_:)), device: device)
            wake.toolTip = wakeInfo.help
            wake.setAccessibilityLabel(wakeInfo.title + " · " + name)
            wake.setAccessibilityHelp(wakeInfo.help)
            wake.isEnabled = app.canWake(device)
            deviceStack.addSubview(wake)
            let command = app.primaryControl(device)
            let info = command.label
            let touch = button(info.title, NSRect(x: 320, y: base+56, width: 117, height: 33),
                               symbol: info.symbol, action: #selector(authorize(_:)), device: device)
            touch.touchControl = command
            touch.toolTip = info.help
            touch.setAccessibilityLabel(info.title + " · " + name)
            touch.setAccessibilityHelp(info.help)
            touch.isEnabled = app.controlEnabled(command, for: device)
            deviceStack.addSubview(touch)
            let more = button("", NSRect(x: 441, y: base+36, width: 34, height: 33),
                              symbol: "ellipsis.circle", action: #selector(editDevice(_:)), device: device)
            more.isBordered = false
            more.setAccessibilityLabel(name + "的更多操作")
            more.toolTip = "立即锁定、检查屏幕状态，管理锁定、唤醒和指纹解锁权限，或取消配对"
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
    @objc private func changeIconStyle() {
        let index = iconPicker.selectedSegment
        guard MenuIconStyle.allCases.indices.contains(index) else { return }
        app.setMenuIconStyle(MenuIconStyle.allCases[index])
    }
    @objc private func changeMonitoring() { app.setPaused(pauseSwitch.state == .off) }
    @objc private func changeGlow() { app.setGlowVisible(glowSwitch.state == .on) }
    @objc private func previewGlow() {
        if let screen = window?.screen { app.previewGlow(on: screen) }
    }
    @objc private func changeVisibility() { app.setIconVisible(iconSwitch.state == .on) }
    @objc private func showCatalog() { app.openPage(.catalog) }
    @objc private func showUpdates(_ sender: NSButton) { showMenu(sender, app.configureUpdates) }
    @objc private func changeDwell(_ sender: NSButton) { showMenu(sender, app.configureTiming) }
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
    @objc private func authorize(_ sender: DeviceButton) {
        guard let d = device(sender), let command = sender.touchControl else { return }
        app.performControl(command, for: d)
    }
    @objc private func wakeNow(_ sender: DeviceButton) {
        if let d = device(sender) { app.connect(d, mode: .manual) }
    }
    @objc private func clearNotice() { app.notices.clear() }
    @objc private func done() { window?.performClose(nil) }
    @objc private func quitApp() { NSApp.terminate(nil) }
}
