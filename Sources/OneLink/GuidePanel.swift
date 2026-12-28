import AppKit
import LinkCore

private class GuideGroup: NSView {
    override var isFlipped: Bool { true }
}

private final class GuideBackground: GuideGroup {
    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let rect = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 22, yRadius: 22)
        (dark ? NSColor(srgbRed: 0.166, green: 0.173, blue: 0.185, alpha: 1) : .windowBackgroundColor).setFill()
        rect.fill()
        NSColor.labelColor.withAlphaComponent(0.13).setStroke()
        rect.lineWidth = 1
        rect.stroke()
    }
}

final class GuidePanel: NSPanel {
    private let demos: [GuideDemo]
    private let screens: [Panel]
    private let paused: Bool
    private let canvas = GuideBackground()
    private let selector = NSPopUpButton()
    private let tips = GuideGroup()
    private let footer = GuideGroup()
    private let setup = NSButton()
    private let details = GuideGroup()
    private let replay = NSButton()
    private let mark = OwlMark(frame: NSRect(x: 17, y: 14, width: 44, height: 44))
    private var timer: Timer?
    let illustration: WakeIllustration

    override var canBecomeKey: Bool { true }

    init(demos: [GuideDemo], screens: [Panel], paused: Bool, showsGlow: Bool) {
        self.demos = demos
        self.screens = screens
        self.paused = paused
        let index = demos.firstIndex { $0.edge != nil } ?? 0
        illustration = WakeIllustration(demo: demos[index], showsGlow: showsGlow)
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 416),
            styleMask: [.borderless], backing: .buffered, defer: false)
        title = "唤邻使用说明"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        contentView = canvas
        buildHeader(selected: index)
        canvas.addSubview(illustration)
        canvas.addSubview(tips)
        canvas.addSubview(footer)
        buildFooter()
        details.isHidden = demos[index].deviceID != nil
        updateLayout()
    }

    @discardableResult
    private func label(
        _ text: String, in parent: NSView, x: CGFloat, y: CGFloat, width: CGFloat,
        size: CGFloat = 13, weight: NSFont.Weight = .regular
    ) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: size, weight: weight)
        field.frame = NSRect(x: x, y: y, width: width, height: ceil(size * 1.6))
        field.maximumNumberOfLines = 1
        field.lineBreakMode = .byTruncatingTail
        parent.addSubview(field)
        return field
    }

    private func buildHeader(selected index: Int) {
        canvas.addSubview(mark)
        let secondary = demos.count > 1 || demos[index].screenID != nil || demos[index].edge == nil || paused
        label("如何唤醒另一台 Mac", in: canvas, x: 69, y: secondary ? 11 : 24, width: 310, size: 18, weight: .semibold)
        if demos.count > 1 {
            selector.frame = NSRect(x: 64, y: 36, width: 305, height: 23)
            selector.controlSize = .small
            selector.setAccessibilityLabel("选择要演示的设备和方向")
            for (i, demo) in demos.enumerated() {
                let title = [demo.name, screenName(demo), demo.edge?.label ?? "右侧示例"]
                    .compactMap { $0 }.joined(separator: " · ")
                // NSPopUpButton otherwise merges entries with identical display names.
                selector.addItem(withTitle: String(i))
                selector.lastItem?.title = title
                selector.lastItem?.toolTip = title
            }
            selector.selectItem(at: index)
            selector.target = self
            selector.action = #selector(changeDemo)
            canvas.addSubview(selector)
        } else if secondary {
            let subtitle = NSTextField(labelWithString: "")
            let demo = demos[index]
            var info = [String]()
            if paused { info.append("边缘唤醒已暂停") }
            if demo.edge == nil {
                info.append("以右侧为例")
            } else if let name = screenName(demo) {
                info.append(name + " · " + demo.displayEdge.label)
            }
            subtitle.stringValue = info.joined(separator: " · ")
            subtitle.toolTip = subtitle.stringValue
            subtitle.font = .systemFont(ofSize: 12)
            subtitle.textColor = .secondaryLabelColor
            subtitle.lineBreakMode = .byTruncatingTail
            subtitle.frame = NSRect(x: 69, y: 39, width: 306, height: 19)
            canvas.addSubview(subtitle)
        }
        replay.title = "重播演示"
        replay.target = self
        replay.action = #selector(replayDemo)
        replay.isBordered = false
        replay.image = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: nil)
        replay.imagePosition = .imageLeading
        replay.font = .systemFont(ofSize: 12, weight: .medium)
        replay.contentTintColor = .linkColor
        replay.frame = NSRect(x: 392, y: 22, width: 86, height: 28)
        replay.toolTip = "仅播放示意动画，不会唤醒设备"
        replay.setAccessibilityLabel("重播演示")
        canvas.addSubview(replay)
    }

    private func screenName(_ demo: GuideDemo) -> String? {
        screens.first { $0.id == demo.screenID }?.name
    }

    private func row(_ symbol: String, _ text: String, in group: NSView, y: CGFloat, size: CGFloat = 13) {
        let image = NSImageView(frame: NSRect(x: 5, y: y, width: 17, height: 17))
        image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        image.contentTintColor = .secondaryLabelColor
        image.setAccessibilityElement(false)
        group.addSubview(image)
        label(text, in: group, x: 31, y: y - 1, width: 421, size: size)
    }

    private func buildFooter() {
        let line = NSBox(frame: NSRect(x: 0, y: 0, width: 452, height: 1))
        line.boxType = .separator
        footer.addSubview(line)
        setup.isBordered = false
        setup.imagePosition = .imageLeading
        setup.alignment = .left
        setup.title = " 配对与设备授权"
        setup.font = .systemFont(ofSize: 13, weight: .medium)
        setup.frame = NSRect(x: 0, y: 11, width: 180, height: 30)
        setup.target = self
        setup.action = #selector(toggleSetup)
        footer.addSubview(setup)
        let done = NSButton(title: "知道了", target: self, action: #selector(finish))
        done.bezelStyle = .rounded
        done.keyEquivalent = "\r"
        done.frame = NSRect(x: 354, y: 9, width: 98, height: 33)
        footer.addSubview(done)
        let steps = [
            ("network", "两台 Mac 连接同一局域网，打开唤邻主界面，允许访问本地网络。"),
            ("plus.circle", "点“添加 Mac”选择对方。配对码一致时，在两台 Mac 上分别确认。"),
            ("display.2", "通过“通用控制”跨屏一次，或点设备名下方的方向按钮手动选边。"),
            ("lock", "在对方设备菜单允许锁定，再从本机菜单点“立即锁定”。"),
            ("touchid", "只想亮屏无需授权。用指纹解锁请点“申请授权”再点“发送申请”。"),
            ("person.badge.clock", "2 分钟内到目标 Mac 点“审核申请”，按提示开启辅助功能。"),
            ("lock.shield", "在目标 Mac 输入该机登录密码，点“保存并允许”。点“…”可撤销。"),
            ("rectangle.righthalf.inset.filled", "碰边默认只亮屏。可在设备菜单开启“碰边唤醒后请求指纹”。"),
            ("lock.open", "指纹通过后目标 Mac 自动填写解锁，进入桌面后显示“已自动解锁”。")
        ]
        details.frame = CGRect(x: 0, y: 46, width: 452, height: CGFloat(steps.count) * 31)
        footer.addSubview(details)
        for (index, step) in steps.enumerated() {
            row(step.0, step.1, in: details, y: 7 + CGFloat(index) * 31, size: 12.5)
        }
    }

    private func updateLayout() {
        let demo = illustration.demo
        tips.subviews.forEach { $0.removeFromSuperview() }
        let side = demo.displayEdge.guideSide
        let pointing =
            demo.edge == nil && demo.deviceID != nil
            ? "还没识别到方向。请在设备名下方选一个方向。"
            : "把鼠标停在屏幕最\(side)边，避开四个角。"
        var rows = [("cursorarrow", pointing)]
        if screens.count > 1 {
            rows.append(("display.2", "在同一台 Mac 的两块屏幕之间移动鼠标，不会触发唤醒。"))
        }
        rows.append(("touchid", "获授权后点“立即唤醒”，对方锁屏时会提示验证本机指纹。"))
        rows.append(("sun.max", "选“仅亮屏”可只点亮屏幕，跳过指纹自动解锁。"))
        rows.append(("lock.open", "指纹通过后，对方自动填写本机保存的密码并进入桌面。"))
        for (i, item) in rows.enumerated() {
            row(item.0, item.1, in: tips, y: CGFloat(i) * 27)
        }
        let sceneHeight: CGFloat = demo.displayEdge.vertical ? 310 : 212
        let notesY = 71 + sceneHeight + 19
        let footerY = notesY + CGFloat(rows.count) * 27 + 7
        let collapsed = details.isHidden
        setup.image = NSImage(
            systemSymbolName: collapsed ? "chevron.right" : "chevron.down", accessibilityDescription: nil)
        setup.setAccessibilityLabel(collapsed ? "展开配对与设备授权步骤" : "收起配对与设备授权步骤")
        let footerHeight: CGFloat = collapsed ? 53 : details.frame.maxY + 12
        let newHeight = footerY + footerHeight
        let visible = (screen ?? NSApp.mainWindow?.screen ?? NSScreen.main)?.visibleFrame
        let height = min(newHeight, visible?.height ?? newHeight)
        var rect = frame
        rect.origin.y += rect.height - height
        rect.size.height = height
        if let visible {
            rect.origin.y = min(max(rect.minY, visible.minY), visible.maxY - height)
        }
        setFrame(rect, display: false)
        if newHeight > height {
            if contentView === canvas {
                let scroll = NSScrollView(frame: NSRect(origin: .zero, size: rect.size))
                scroll.hasVerticalScroller = true
                scroll.scrollerStyle = .overlay
                scroll.drawsBackground = false
                contentView = scroll
                scroll.documentView = canvas
            }
        } else if contentView !== canvas {
            contentView = canvas
        }
        canvas.frame = NSRect(x: 0, y: 0, width: 500, height: newHeight)
        illustration.frame = NSRect(x: 20, y: 71, width: 460, height: sceneHeight)
        tips.frame = NSRect(x: 24, y: notesY, width: 452, height: footerY - notesY)
        footer.frame = NSRect(x: 24, y: footerY, width: 452, height: footerHeight)
        canvas.needsDisplay = true
    }

    func showDemo(near parent: NSWindow?) {
        if let parent, parent.isVisible, let screen = parent.screen {
            let bounds = screen.visibleFrame
            let x = min(max(parent.frame.midX - frame.width / 2, bounds.minX), bounds.maxX - frame.width)
            let y = min(max(parent.frame.midY - frame.height / 2, bounds.minY), bounds.maxY - frame.height)
            setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
        } else {
            center()
        }
        defer {
            timer?.invalidate()
            orderOut(nil)
        }
        replayDemo()
        NSApp.runModal(for: self)
    }

    @objc private func changeDemo() {
        let index = selector.indexOfSelectedItem
        guard demos.indices.contains(index) else { return }
        illustration.demo = demos[index]
        updateLayout()
        replayDemo()
    }

    @objc func replayDemo() {
        timer?.invalidate()
        mark.eye = 0
        let demo = illustration.demo
        let quiet = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        replay.isHidden = quiet
        illustration.elapsed = quiet ? demo.finish : 0
        guard !quiet else { return }
        let start = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            self.illustration.elapsed = min(elapsed, demo.finish)
            // This is a local preview only. No status-bar or live wake events.
            let sinceLight = elapsed - demo.trigger - 0.31
            if sinceLight >= 0 {
                self.mark.eye = WakePose(elapsed: sinceLight).eye
                if sinceLight >= WakePose.duration { timer.invalidate() }
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .modalPanel)
    }

    @objc func toggleSetup() {
        details.isHidden.toggle()
        updateLayout()
        if !details.isHidden { details.scrollToVisible(details.bounds) }
    }
    @objc private func finish() {
        if NSApp.modalWindow === self { NSApp.stopModal() }
    }
    override func cancelOperation(_ sender: Any?) { finish() }
    override func performClose(_ sender: Any?) { finish() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "w" {
            finish()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
