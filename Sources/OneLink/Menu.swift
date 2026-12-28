import AppKit
import LinkCore
import Sparkle

private final class ActionItem: NSMenuItem {
    var actionBlock: (() -> Void)?
    @objc func performAction() { actionBlock?() }
}

@MainActor
private extension String {
    // AppKit sizes the entire menu to its widest item. Character counts alone
    // are poor predictors of the size of mixed Chinese, Latin and emoji labels.
    func menuFit(_ width: CGFloat = 144) -> String {
        let font = NSFont.menuFont(ofSize: 0)
        func fits(_ value: String) -> Bool {
            (value as NSString).size(withAttributes: [.font: font]).width <= width
        }
        let line = split(whereSeparator: \.isNewline).joined(separator: " ")
        if fits(line) { return line }
        var compact = "…"
        for count in 1...max(1, min(64, line.count)) {
            let tail = count / 3
            let next = "\(line.prefix(count - tail))…\(line.suffix(tail))"
            if !fits(next) { break }
            compact = next
        }
        return compact
    }
}

@MainActor
private extension NSMenuItem {
    func setDetail(_ text: String, label: String? = nil) {
        title = (label ?? text).menuFit()
        toolTip = text == title ? nil : text
        setAccessibilityLabel(text)
    }
}

private extension NSMenu {
    @discardableResult
    func row(_ title: String, _ symbol: String? = nil, _ block: (() -> Void)? = nil) -> NSMenuItem {
        let line = ActionItem(title: title, action: #selector(ActionItem.performAction), keyEquivalent: "")
        line.target = line
        line.actionBlock = block
        line.isEnabled = block != nil
        if let symbol {
            line.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        addItem(line)
        return line
    }

    func section(_ title: String) {
        if #available(macOS 14, *) { addItem(.sectionHeader(title: title)) }
        else { row(title) }
    }
    func branch(_ title: String, _ symbol: String) -> NSMenu {
        let line = row(title, symbol)
        let sub = NSMenu(title: title)
        sub.appearance = appearance
        sub.autoenablesItems = false
        line.isEnabled = true
        line.submenu = sub
        return sub
    }
}

extension OneLink: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        menuVisible = true
        if menu === self.menu { reactToMenuClick() }
    }
    func menuDidClose(_ menu: NSMenu) { menuVisible = false }

    private enum Row: Int { case notice = 501, dismiss, link, status, wake, lock }

    func displayName(for device: Neighbor) -> String {
        WakeShortcut.items(for: devices).first(where: { $0.id == device.id })?.fullName ?? device.name
    }

    func syncMenuNotice() {
        if let row = menu.item(withTag: Row.notice.rawValue) {
            let text = message ?? ""
            let short = notices.menuTitle ?? text
            row.title = short.menuFit() == short ? short : "查看完整提示…"
            row.image = NSImage(systemSymbolName: notices.kind.symbol, accessibilityDescription: nil)
            row.toolTip = message
            row.setAccessibilityLabel(message)
            row.setAccessibilityHelp("在主界面查看完整提示")
            row.isHidden = message == nil
        }
        menu.item(withTag: Row.dismiss.rawValue)?.isHidden = message == nil
    }

    func linkSummary(_ device: Neighbor, compact: Bool = false) -> String {
        let state: String
        if isConnected(device) {
            state = compact ? "已直连" : "已加密直连"
        } else {
            state = nearby.contains { $0.id == device.id } ? (compact ? "未连接" : "已发现 · 尚未连接") : "离线"
        }
        if device.allowsLock {
            if compact { return state + (device.allowsWake ? " · 可唤醒、锁定" : " · 仅可锁定") }
            return state + (device.allowsWake ? " · 允许对方唤醒、锁定本机" : " · 允许锁定本机，禁止唤醒")
        }
        if compact { return state + (device.allowsWake ? " · 可唤醒本机" : " · 禁止唤醒本机") }
        return state + (device.allowsWake ? " · 允许对方唤醒本机" : " · 已禁止对方唤醒本机")
    }

    private func menuStatus(_ id: UUID) -> String? {
        let status = touch.status(id) ?? latest[id]
        if devices.count == 1, notices.kind == .success, status == notices.menuTitle { return nil }
        return status
    }

    func syncMenuDetails() {
        for item in menu.items {
            guard let id = item.representedObject as? UUID else { continue }
            if item.tag == Row.wake.rawValue {
                item.isEnabled = devices.first(where: { $0.id == id }).map(canWake) ?? false
            } else if item.tag == Row.lock.rawValue {
                guard let device = devices.first(where: { $0.id == id }) else { item.isEnabled = false; continue }
                updateLockItem(item, for: device)
            } else if item.tag == Row.link.rawValue, let d = devices.first(where: { $0.id == id }) {
                item.setDetail(linkSummary(d), label: linkSummary(d, compact: true))
            } else if item.tag == Row.status.rawValue {
                let status = menuStatus(id)
                item.setDetail(status ?? "")
                item.isHidden = status == nil
            }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        menu.removeAllItems()
        refreshLayout()
        let shortcuts = WakeShortcut.items(for: devices) { $0.menuFit(devices.count == 1 ? 136 : 88) }
        menu.section(shortcuts.count == 1 ? "唤邻 · \(shortcuts[0].name)" : "唤邻   OneLink")
        if shortcuts.isEmpty {
            menu.row("立即唤醒", "sun.max").toolTip = "请先添加一台 Mac"
            menu.row("立即锁定", "lock").toolTip = "请先添加一台 Mac"
        }
        for (device, shortcut) in zip(devices, shortcuts) {
            addWakeItem(for: device, title: shortcut.title, name: shortcut.fullName, in: menu)
            addLockItem(for: device, title: shortcut.lockTitle, in: menu)
        }
        menu.addItem(.separator())
        menu.row("进入主界面", "macwindow") { [weak self] in self?.openMain() }
        menu.row("设置…", "gearshape") { [weak self] in self?.openSettings() }.keyEquivalent = ","
        menu.addItem(.separator())
        configureNearby(menu.branch("添加附近的 Mac", "plus.circle"))
        menu.row(paused ? "恢复边缘唤醒" : "暂停边缘唤醒", paused ? "play.circle" : "pause.circle") { [weak self] in
            guard let self else { return }
            self.setPaused(!self.paused)
        }
        let timing = menu.branch("停留时间　\(dwellTime.text) 秒", "timer")
        configureTiming(timing)
        menu.row("") { [weak self] in
            self?.openMain()
        }.tag = Row.notice.rawValue
        menu.row("关闭提示", "xmark.circle") { [weak self] in self?.notices.clear() }.tag = Row.dismiss.rawValue
        syncMenuNotice()
        if !devices.isEmpty { menu.addItem(.separator()) }
        for (d, shortcut) in zip(devices, shortcuts) {
            let links = d.positions(in: layout)
            let position = d.manualEdge.map { "手动 · " + $0.label } ?? links.first.map { link in
                (screens.first(where: { $0.id == link.screenID })?.name ?? "显示器") + " · " + link.edge.label
            } ?? "等待识别排列"
            let edge = d.manualEdge ?? links.first?.edge
            let sub = menu.branch(shortcut.name, edge?.symbol ?? "display")
            menu.items.last?.toolTip = shortcut.fullName
            let detail = menu.row("")
            detail.setDetail(position + (links.count > 1 && d.manualEdge == nil ? " 等 \(links.count) 处" : ""))
            detail.indentationLevel = 1
            let link = menu.row("")
            link.setDetail(linkSummary(d), label: linkSummary(d, compact: true))
            link.indentationLevel = 1
            link.tag = Row.link.rawValue
            link.representedObject = d.id
            let status = menuStatus(d.id)
            let info = menu.row("")
            info.setDetail(status ?? "")
            info.indentationLevel = 1
            info.tag = Row.status.rawValue
            info.representedObject = d.id
            info.isHidden = status == nil
            configureDevice(sub, d, includeWake: false)
        }
        menu.addItem(.separator())
        menu.row("使用说明", "questionmark.circle") { [weak self] in self?.showInstructions() }
        let website = menu.row("应用主页与源码…", "arrow.up.right.square") { [weak self] in
            self?.openPage(.oneLink)
        }
        website.toolTip = "在浏览器打开唤邻的介绍，点“源代码”可查看 GitHub 仓库"
        website.setAccessibilityHelp(website.toolTip)
        addUpdateCheck(to: menu)
        menu.addItem(.separator())
        menu.row("退出唤邻", "power") { NSApp.terminate(nil) }.keyEquivalent = "q"
    }

    func openPage(_ page: AppPage) {
        guard !NSWorkspace.shared.open(page.url) else { return }
        alert("无法打开网页", "请在浏览器中打开 \(page.rawValue)")
    }

    private func addUpdateCheck(to menu: NSMenu) {
        menu.row("检查更新…", "arrow.triangle.2.circlepath") { [weak self] in
            guard let self, self.updates.updater.canCheckForUpdates else { return }
            NSApp.activate(ignoringOtherApps: true)
            self.updates.checkForUpdates(nil)
        }.isEnabled = updates.updater.canCheckForUpdates
    }

    // Re-read Sparkle's preferences each time. Its own update dialog can change them.
    func configureUpdates(_ menu: NSMenu) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        menu.section("唤邻  \(version)")
        addUpdateCheck(to: menu)
        menu.addItem(.separator())
        let updater = updates.updater
        let checks = menu.row("自动检查更新") {
            updater.automaticallyChecksForUpdates.toggle()
        }
        checks.state = updater.automaticallyChecksForUpdates ? .on : .off
        let download = menu.row("自动下载并在退出时安装") {
            updater.automaticallyDownloadsUpdates.toggle()
        }
        download.isEnabled = updater.automaticallyChecksForUpdates
        download.state = download.isEnabled && updater.automaticallyDownloadsUpdates ? .on : .off
    }

    @objc func showInstructions() {
        NSApp.activate(ignoringOtherApps: true)
        if let modal = NSApp.modalWindow {
            modal.makeKeyAndOrderFront(nil)
            return
        }
        let previous = occupied
        occupied = true
        defer { occupied = previous }
        refreshLayout()
        let demos = GuideDemo.options(devices: devices, layout: layout, dwell: dwellTime)
        let guide = GuidePanel(demos: demos, screens: screens, paused: paused, showsGlow: showsGlow)
        guide.showDemo(near: NSApp.keyWindow)
    }

    func configureTiming(_ timing: NSMenu) {
        for duration in DwellTime.presets {
            let title = duration == .standard ? "\(duration.text) 秒（默认）" : "\(duration.text) 秒"
            let choice = timing.row(title) { [weak self] in self?.setDwell(duration) }
            choice.state = dwellTime == duration ? .on : .off
        }
        timing.addItem(.separator())
        let custom = timing.row("自定义…") { [weak self] in self?.customDwell() }
        custom.state = DwellTime.presets.contains(dwellTime) ? .off : .on
    }

    func configureNearby(_ add: NSMenu) {
        let matches = nearby.filter { mac in !devices.contains { $0.id == mac.id } }
        if let networkIssue { add.row(networkIssue, "exclamationmark.triangle") }
        if needsIdentity {
            add.row("重试读取设备密钥", "arrow.clockwise") { [weak self] in self?.startDirectLink() }
            add.row("创建新的直连身份…", "key") { [weak self] in self?.recoverIdentity() }
            return
        }
        guard !matches.isEmpty else {
            add.section("暂未发现新的 Mac")
            add.row("请让两台 Mac 连接同一局域网，")
            add.row("并打开相同版本的唤邻。")
            return
        }
        add.section("选择要配对的 Mac")
        for mac in matches {
            add.row(mac.name, "desktopcomputer") { [weak self] in self?.startPairing(mac) }
        }
    }

    private func addWakeItem(for d: Neighbor, title: String, name: String, in menu: NSMenu) {
        let info = manualWakeLabel(d)
        let wake = menu.row(title, info.symbol ?? "sun.max") { [weak self] in
            guard let self, let current = self.devices.first(where: { $0.id == d.id && $0.publicKey == d.publicKey }),
                  self.canWake(current) else { return }
            self.connect(current, mode: .manual)
        }
        wake.representedObject = d.id
        wake.tag = Row.wake.rawValue
        wake.toolTip = "\(name) · \(info.help)"
        wake.setAccessibilityLabel("立即唤醒 · \(name)")
        wake.setAccessibilityHelp(info.help)
        wake.isEnabled = canWake(d)
    }

    private func updateLockItem(_ item: NSMenuItem, for device: Neighbor) {
        let name = displayName(for: device)
        let help = screenLock.guidance(for: device) ?? "锁定「\(name)」的屏幕，保留正在运行的应用。"
        item.toolTip = help
        item.setAccessibilityLabel("立即锁定 · \(name)")
        item.setAccessibilityHelp(help)
        item.isEnabled = screenLock.canRequest(device)
    }

    private func addLockItem(for d: Neighbor, title: String, in menu: NSMenu) {
        let lock = menu.row(title, "lock") { [weak self] in self?.screenLock.request(d) }
        lock.representedObject = d.id
        lock.tag = Row.lock.rawValue
        updateLockItem(lock, for: d)
    }

    func configureDevice(_ sub: NSMenu, _ d: Neighbor, includeWake: Bool = true) {
        if includeWake {
            addWakeItem(for: d, title: manualWakeLabel(d).title, name: displayName(for: d), in: sub)
            addLockItem(for: d, title: "立即锁定", in: sub)
        }
        // The grant may arrive while reconnecting. Keep this choice available even offline.
        addTouchItem(.displayOnly, for: d, in: sub)
        sub.row("检查屏幕状态", "arrow.clockwise") { [weak self] in self?.connect(d, mode: .check) }.isEnabled = canWake(d)
        sub.addItem(.separator())
        let lock = sub.row("允许对方锁定本机", "lock.shield") { [weak self] in
            self?.screenLock.togglePermission(d)
        }
        lock.state = d.allowsLock ? .on : .off
        lock.toolTip = "允许「\(displayName(for: d))」通过苹果菜单锁定本机。需要辅助功能权限，不影响唤醒或指纹解锁。"
        lock.setAccessibilityHelp(lock.toolTip)
        if d.allowsLock && !LocalScreenLock.hasAccessibility {
            sub.row("为锁定开启辅助功能…", "exclamationmark.shield") { [weak self] in
                self?.screenLock.explainIfNeeded(for: d)
            }
        }
        sub.addItem(.separator())
        sub.section("用指纹自动解锁对方")
        let outbound = outgoingControl(d)
        if outbound != .displayOnly { addTouchItem(outbound, for: d, in: sub) }
        let auto = sub.row("碰边唤醒后请求指纹", "rectangle.righthalf.inset.filled") { [weak self] in self?.toggleTouchOnWake(d) }
        auto.toolTip = "鼠标碰边点亮对方屏幕后，若对方已锁屏则自动弹出 Touch ID 并解锁对方 Mac"
        auto.setAccessibilityHelp(auto.toolTip)
        auto.state = d.touchOnWake == true ? .on : .off
        auto.isEnabled = touch.canApprove(d.id) || d.touchOnWake == true
        if touch.canApprove(d.id) {
            sub.row("放弃对方授予的权限…", "minus.circle") { [weak self] in self?.touch.relinquish(d) }
        }
        sub.addItem(.separator())
        sub.section("允许对方自动解锁本机")
        addTouchItem(incomingControl(d), for: d, in: sub)
        if d.touchGrant != nil {
            let updatePw = sub.row("更新本机解锁密码…", "key") { [weak self] in self?.touch.updatePassword(d) }
            updatePw.isEnabled = !touch.prompting && !occupied
            if !LockScreenUnlocker.hasAccessibility {
                sub.row("开启辅助功能权限…", "exclamationmark.shield") { [weak self] in
                    self?.explainAccessibility()
                }
            }
        }
        sub.addItem(.separator())
        addTouchItem(.explain, for: d, in: sub)
        sub.row("重置本机指纹密钥…", "arrow.clockwise") { [weak self] in self?.touch.resetSigningKey() }
            .isEnabled = !touch.prompting
        sub.addItem(.separator())
        sub.section("触发边缘")
        configureDirections(sub, d)
        sub.addItem(.separator())
        let permission = sub.row("允许对方唤醒本机", "display") { [weak self] in
            self?.changeWakePermission(d)
        }
        permission.state = d.allowsWake ? .on : .off
        permission.toolTip = "点亮本机屏幕不需要辅助功能或密码。关闭后也会撤销对方的指纹解锁授权。"
        permission.setAccessibilityHelp(permission.toolTip)
        sub.row("取消配对…", "minus.circle") { [weak self] in self?.forget(d) }
    }

    private func changeWakePermission(_ peer: Neighbor) {
        guard !occupied, let current = devices.first(where: { $0.id == peer.id }),
              current.allowsWake == peer.allowsWake else { return }
        if current.allowsWake, let grant = current.touchGrant {
            occupied = true
            defer { occupied = false }
            let alert = AppIdentity.makeAlert()
            alert.messageText = "停止允许「\(displayName(for: current))」唤醒这台 Mac？"
            alert.informativeText = "同时会撤销对方的指纹解锁授权，并删除为该设备保存的登录密码。重新开启亮屏后，指纹解锁仍需单独授权。"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "关闭并撤销授权").hasDestructiveAction = true
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertSecondButtonReturn,
                  devices.first(where: { $0.id == current.id })?.touchGrant == grant else { return }
        }
        setAllowsWake(!current.allowsWake, for: current)
        if !current.allowsWake {
            notices.show("已允许对方点亮本机屏幕。指纹解锁需另行授权。", kind: .success, menuTitle: "已允许亮屏")
        }
    }

    private func addTouchItem(_ command: TouchControl, for d: Neighbor, in menu: NSMenu) {
        let info = command.label
        let title = command == .manage ? "管理或撤销授权…" : info.title
        let item = menu.row(title, info.symbol) { [weak self] in self?.performControl(command, for: d) }
        item.toolTip = info.help
        item.setAccessibilityHelp(info.help)
        item.isEnabled = controlEnabled(command, for: d)
    }

    func configureDirections(_ sub: NSMenu, _ d: Neighbor) {
        for option in [nil] + Edge.allCases.map(Optional.some) {
            let entry = sub.row(option?.label ?? "跟随通用控制", option?.symbol ?? "display.2") { [weak self] in
                guard let self, let i = self.devices.firstIndex(where: { $0.id == d.id }) else { return }
                self.devices[i].manualEdge = option
                Store.neighbors = self.devices
                self.notices.clear()
                self.updateIcon()
                self.resume()
            }
            entry.state = option == d.manualEdge ? .on : .off
            entry.isEnabled = !busy.contains(d.id)
        }
    }

    private func customDwell() {
        occupied = true
        defer { occupied = false }
        let dialog = AppIdentity.makeAlert()
        dialog.messageText = "自定义停留时间"
        dialog.informativeText = "鼠标在屏幕边缘停留多久后唤醒另一台 Mac？可设置 0.05 到 5 秒，最多三位小数。"
        let input = NSTextField(string: dwellTime.text)
        input.setAccessibilityLabel("停留时间（秒）")
        input.alignment = .right
        input.font = .monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        let units = NSTextField(labelWithString: "秒")
        let controls = NSStackView(views: [input, units])
        controls.spacing = 8
        controls.frame = NSRect(x: 0, y: 0, width: 220, height: 28)
        input.widthAnchor.constraint(equalToConstant: 180).isActive = true
        dialog.accessoryView = controls
        dialog.addButton(withTitle: "保存")
        dialog.addButton(withTitle: "取消")
        dialog.window.initialFirstResponder = input
        NSApp.activate(ignoringOtherApps: true)
        while dialog.runModal() == .alertFirstButtonReturn {
            if let value = DwellTime(input: input.stringValue) {
                setDwell(value)
                return
            }
            dialog.informativeText = "请输入 0.05 到 5 之间的秒数，最多三位小数，例如 0.25。"
            input.selectText(nil)
        }
    }

    func alert(_ title: String, _ description: String) {
        occupied = true
        defer { occupied = false }
        let a = AppIdentity.makeAlert()
        a.messageText = title
        a.informativeText = description
        a.addButton(withTitle: "知道了")
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    private func forget(_ device: Neighbor) {
        occupied = true
        defer { occupied = false }
        let a = AppIdentity.makeAlert()
        a.messageText = "取消与“\(displayName(for: device))”的配对？"
        a.informativeText = "两台 Mac 将无法再互相唤醒、锁定或通过指纹自动解锁，本机为对方保存的解锁密码也会删除。要恢复使用，需重新配对并授权。"
        a.addButton(withTitle: "保留配对")
        a.addButton(withTitle: "取消配对").hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        unpair(device)
    }
}
