import AppKit
import LinkCore
import Sparkle

private final class ActionItem: NSMenuItem {
    var actionBlock: (() -> Void)?
    @objc func performAction() { actionBlock?() }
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
    func menuWillOpen(_ menu: NSMenu) { menuVisible = true }
    func menuDidClose(_ menu: NSMenu) { menuVisible = false }

    private enum Row: Int { case notice = 501, dismiss, link, status }

    func syncMenuNotice() {
        if let row = menu.item(withTag: Row.notice.rawValue) {
            row.title = message ?? ""
            row.isHidden = message == nil
        }
        menu.item(withTag: Row.dismiss.rawValue)?.isHidden = message == nil
    }

    func linkSummary(_ device: Neighbor) -> String {
        let state: String
        if isConnected(device) {
            state = "已加密直连"
        } else {
            state = nearby.contains { $0.id == device.id } ? "已发现 · 尚未连接" : "离线"
        }
        return state + (device.allowsWake ? " · 允许对方唤醒本机" : " · 已禁止对方唤醒本机")
    }

    func syncMenuDetails() {
        for item in menu.items {
            guard let id = item.representedObject as? UUID else { continue }
            if item.tag == Row.link.rawValue, let d = devices.first(where: { $0.id == id }) {
                item.title = linkSummary(d)
            } else if item.tag == Row.status.rawValue {
                let status = latest[id]
                item.title = status ?? ""
                item.isHidden = status == nil
            }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        menu.removeAllItems()
        refreshLayout()
        menu.section("唤邻   OneLink")
        menu.row(paused ? "恢复边缘唤醒" : "暂停边缘唤醒", paused ? "play.circle" : "pause.circle") { [weak self] in
            guard let self else { return }
            self.setPaused(!self.paused)
        }
        let timing = menu.branch("停留时间　\(dwellTime.text) 秒", "timer")
        configureTiming(timing)
        menu.row("", "exclamationmark.triangle").tag = Row.notice.rawValue
        menu.row("关闭提示", "xmark.circle") { [weak self] in self?.notices.clear() }.tag = Row.dismiss.rawValue
        syncMenuNotice()
        if !devices.isEmpty { menu.addItem(.separator()) }
        for d in devices {
            let links = d.positions(in: layout)
            let position = d.manualEdge.map { "手动 · " + $0.label } ?? links.first.map { link in
                (screens.first(where: { $0.id == link.screenID })?.name ?? "显示器") + " · " + link.edge.label
            } ?? "等待识别排列"
            let edge = d.manualEdge ?? links.first?.edge
            let sub = menu.branch(d.name, edge?.symbol ?? "display")
            let detail = menu.row(position + (links.count > 1 && d.manualEdge == nil ? " 等 \(links.count) 处" : ""))
            detail.indentationLevel = 1
            let link = menu.row(linkSummary(d))
            link.indentationLevel = 1
            link.tag = Row.link.rawValue
            link.representedObject = d.id
            let status = latest[d.id]
            let info = menu.row(status ?? "")
            info.indentationLevel = 1
            info.tag = Row.status.rawValue
            info.representedObject = d.id
            info.isHidden = status == nil
            configureDevice(sub, d)
        }
        menu.addItem(.separator())
        configureNearby(menu.branch("添加附近的 Mac", "plus.circle"))
        menu.row("设置…", "gearshape") { [weak self] in self?.openSettings() }.keyEquivalent = ","
        menu.row("使用说明", "questionmark.circle") { [weak self] in self?.showInstructions() }
        addUpdateCheck(to: menu)
        menu.addItem(.separator())
        menu.row("退出唤邻", "power") { NSApp.terminate(nil) }.keyEquivalent = "q"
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
            add.row("请在同一局域网的另一台 Mac 上打开唤邻。")
            return
        }
        add.section("选择要配对的 Mac")
        for mac in matches {
            add.row(mac.name, "desktopcomputer") { [weak self] in self?.startPairing(mac) }
        }
    }

    func configureDevice(_ sub: NSMenu, _ d: Neighbor) {
        sub.row("立即唤醒", "sun.max") { [weak self] in self?.connect(d, mode: .manual) }.isEnabled = !busy.contains(d.id)
        sub.row("检查屏幕状态", "arrow.clockwise") { [weak self] in self?.connect(d, mode: .check) }.isEnabled = !busy.contains(d.id)
        sub.addItem(.separator())
        sub.section("触发边缘")
        configureDirections(sub, d)
        sub.addItem(.separator())
        let permission = sub.row("允许对方唤醒本机", "display") { [weak self] in
            self?.setAllowsWake(!d.allowsWake, for: d)
        }
        permission.state = d.allowsWake ? .on : .off
        sub.row("取消配对…", "minus.circle") { [weak self] in self?.forget(d) }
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
        a.messageText = "取消与“\(device.name)”的配对？"
        a.informativeText = "两台 Mac 将无法再互相唤醒。要恢复使用，需重新配对。"
        a.addButton(withTitle: "保留配对")
        a.addButton(withTitle: "取消配对").hasDestructiveAction = true
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertSecondButtonReturn else { return }
        unpair(device)
    }
}
