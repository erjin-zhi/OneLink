import AppKit
import LinkCore
import OSLog
import Sparkle

let events = Logger(subsystem: "app.onelink.wakeneighbor", category: "Edge")

@MainActor
final class OneLink: NSObject, NSApplicationDelegate {
    nonisolated static let revealNotification = Notification.Name("app.onelink.wakeneighbor.showSettings")
    private var settingsController: SettingsWindow?
    private(set) var showsIcon = UserDefaults.standard.object(forKey: "showMenuBarIcon") as? Bool ?? true
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menu = NSMenu()
    let updates = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
    private var link: DirectLink?
    var needsIdentity: Bool { link == nil }
    var networkIssue: String?
    var canReceivePairing: Bool { settingsController?.window?.isVisible == true && NSApp.modalWindow == nil }
    var nearby: [NearbyMac] = []
    var devices = Store.neighbors
    var screens = Panel.current()
    var layout: [LinkPosition] = []
    var paused = UserDefaults.standard.bool(forKey: "paused")
    var occupied = false
    var menuVisible = false
    var busy = Set<UUID>()
    var latest = [UUID: String]()
    let notices = TransientNotice()
    var message: String? { notices.text }
    private(set) var theme = AppTheme.load()
    private(set) var dwellTime = DwellTime.load()
    private(set) var showsGlow = UserDefaults.standard.object(forKey: "showEdgeGlow") as? Bool ?? true
    private let glow = EdgeGlow()
    private let feedback = WakeFeedback()
    private var appearanceObserver: NSKeyValueObservation?
    private var detector = EdgeDetector()
    private var deadlineTimer: Timer?
    private var scheduledDeadline: TimeInterval?
    private var lastAttempt = [UUID: TimeInterval]()
    private var timer: Timer?
    private var active = false
    private var needsMovement = true
    private var previousPoint = NSEvent.mouseLocation

    func applicationDidFinishLaunching(_ notification: Notification) {
        applyTheme()
        // Only packaged apps have a feed and can be replaced by Sparkle.
        if Bundle.main.bundleURL.pathExtension == "app" { updates.startUpdater() }
        feedback.onFrame = { [weak self] eye in self?.settingsController?.mark.eye = eye }
        feedback.onChange = { [weak self] in self?.updateArtwork() }
        appearanceObserver = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.updateArtwork()
            }
        }
        let background = LoginItem.launchesInBackground(arguments: CommandLine.arguments,
            event: NSAppleEventManager.shared().currentAppleEvent)
        if showsGlow { GlowArtwork.prepare() }
        menu.delegate = self
        menu.autoenablesItems = false
        notices.onChange = { [weak self] in
            self?.updateIcon()
            self?.syncMenuNotice()
        }
        item.menu = menu
        item.isVisible = showsIcon
        item.button?.setAccessibilityLabel("唤邻 OneLink")
        updateIcon()
        startDirectLink()
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self, selector: #selector(suspend), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(resume), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(displayChanged), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(displayChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self, selector: #selector(openSettings), name: Self.revealNotification, object: nil)
        distributed.addObserver(self, selector: #selector(suspend), name: .init("com.apple.screenIsLocked"), object: nil)
        distributed.addObserver(self, selector: #selector(resume), name: .init("com.apple.screenIsUnlocked"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resume),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        resume()
        if !background { openSettings() }
        events.notice("Launched. Paired \(self.devices.count), screens \(self.screens.count)")
    }

    func startDirectLink() { connectIdentity(using: LinkIdentity.load) }

    func recoverIdentity() {
        guard needsIdentity, Panel.sessionAvailable else { return }
        let dialog = AppIdentity.makeAlert()
        dialog.messageText = "为这台 Mac 创建新的直连身份？"
        dialog.informativeText = "如果登录钥匙串已解锁，重试后仍无法读取设备密钥，可以创建新身份。旧密钥和记录会保留，新身份需要与每台 Mac 重新配对。请在对方设备上取消旧配对。"
        dialog.addButton(withTitle: "取消")
        dialog.addButton(withTitle: "创建新身份")
        NSApp.activate(ignoringOtherApps: true)
        guard dialog.runModal() == .alertSecondButtonReturn, Panel.sessionAvailable else { return }
        connectIdentity(using: LinkIdentity.startOver)
        if !needsIdentity { resume() }
    }

    private func connectIdentity(using load: () throws -> LinkIdentity) {
        guard needsIdentity else { return }
        do {
            let hub = DirectLink(self, identity: try load())
            devices = Store.neighbors
            networkIssue = nil
            link = hub
            hub.start()
            if devices.isEmpty && Store.hasPreviousPairing {
                notices.show("直连身份已更新，请点“添加 Mac”重新核对配对码。", duration: 45)
            }
        } catch {
            networkIssue = error.localizedDescription
            events.error("Identity unavailable: \(error.localizedDescription, privacy: .public)")
        }
        updateIcon()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc func openSettings() {
        if let modal = NSApp.modalWindow {
            NSApp.activate(ignoringOtherApps: true)
            modal.makeKeyAndOrderFront(nil)
            return
        }
        refreshLayout()
        if settingsController == nil {
            settingsController = SettingsWindow(app: self)
            settingsController?.mark.eye = feedback.eye
            settingsController?.onClose = { [weak self] in self?.settingsController = nil }
        }
        settingsController?.present()
    }

    private func applyTheme() {
        // nil restores live inheritance, including scheduled system changes.
        NSApp.appearance = theme.appearance
        menu.appearance = NSApp.appearance
    }

    func setTheme(_ value: AppTheme) {
        guard theme != value else { return }
        theme = value
        value.save()
        applyTheme()
    }

    func setIconVisible(_ value: Bool) {
        showsIcon = value
        UserDefaults.standard.set(value, forKey: "showMenuBarIcon")
        item.isVisible = value
        updateIcon()
    }

    func setGlowVisible(_ value: Bool) {
        showsGlow = value
        UserDefaults.standard.set(value, forKey: "showEdgeGlow")
        if value { GlowArtwork.prepare() } else { glow.cancel(); feedback.hidePanel() }
        settingsController?.refresh()
    }

    func previewGlow(on screen: NSScreen) {
        guard showsGlow, !detector.isHolding, Panel.sessionAvailable else { return }
        let device = devices.first
        let edge = device?.manualEdge ?? device?.positions(in: layout).first?.edge ?? .right
        let hit = EdgeHit(screen: 0, edge: edge, fraction: 0.5)
        glow.preview(placement: GlowPlacement(hit: hit, screen: screen.frame), duration: dwellTime.seconds)
    }

    func setPaused(_ value: Bool) {
        paused = value
        UserDefaults.standard.set(value, forKey: "paused")
        resume()
        updateIcon()
    }

    func applicationWillTerminate(_ notification: Notification) {
        suspend()
        link?.stop()
    }

    @objc private func displayChanged() {
        link?.reconnect()
        link?.announce()
    }

    func startPairing(_ mac: NearbyMac) { link?.pair(mac) }
    func isConnected(_ device: Neighbor) -> Bool { link?.connected(device.id) == true }
    func unpair(_ device: Neighbor) { link?.forget(device.id, notify: true) }

    func setAllowsWake(_ allowed: Bool, for device: Neighbor) {
        guard let i = devices.firstIndex(where: { $0.id == device.id }) else { return }
        devices[i].allowsWake = allowed
        Store.neighbors = devices
        updateIcon()
    }

    func setDwell(_ value: DwellTime) {
        value.save()
        dwellTime = value
        resume()
        updateIcon()
        events.notice("Saved edge dwell \(value.milliseconds) ms")
    }

    @objc func suspend() {
        active = false
        if !Panel.sessionAvailable { link?.cancelPairing() }
        glow.cancel()
        feedback.cancel()
        timer?.invalidate()
        timer = nil
        deadlineTimer?.invalidate()
        deadlineTimer = nil
        scheduledDeadline = nil
        detector = EdgeDetector(dwell: dwellTime.seconds)
        needsMovement = true
    }

    @objc func resume() {
        suspend()
        refreshLayout()
        previousPoint = NSEvent.mouseLocation
        guard !paused, !devices.isEmpty else { return }
        // Unlock notifications can arrive slightly before WindowServer updates its session.
        // Check the active console and display again at the point of triggering.
        guard Panel.sessionAvailable || screens.contains(where: { CGDisplayIsAsleep($0.display) == 0 }) else { return }
        events.notice("Edge monitoring active")
        active = true
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.sample() } }
        timer.tolerance = 0.005
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refreshLayout() {
        screens = Panel.current()
        layout = LinkLayout.read(localScreens: screens.map(\.id))
        let old = devices
        for i in devices.indices { devices[i].learn(in: layout) }
        if devices != old { Store.neighbors = devices }
        settingsController?.updateDevices()
    }

    // Keep the idle sampling rate low. Recheck the live pointer at the exact
    // deadline too, so a custom duration never has to wait for another full tick.
    private func scheduleDeadline() {
        let deadline = detector.pendingDeadline
        guard deadline != scheduledDeadline else { return }
        deadlineTimer?.invalidate()
        deadlineTimer = nil
        scheduledDeadline = deadline
        guard let deadline else { return }
        let delay = max(0.001, deadline - ProcessInfo.processInfo.systemUptime)
        let wake = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduledDeadline = nil
                self?.deadlineTimer = nil
                self?.sample()
            }
        }
        RunLoop.main.add(wake, forMode: .common)
        deadlineTimer = wake
    }

    private func available(_ device: Neighbor, at time: TimeInterval) -> Bool {
        !busy.contains(device.id) && (lastAttempt[device.id].map { time - $0 >= 12 } ?? true)
    }

    // A pending hold previews the same route that will be checked at the deadline.
    // Moving a few points within the detector's tolerance doesn't restart animation.
    private func beginGlow(_ hold: EdgeHold) {
        guard showsGlow else { return }
        let ids = screens.map(\.id)
        if devices.contains(where: { $0.manualEdge == nil }) {
            layout = LinkLayout.read(localScreens: ids)
        }
        guard case .target(let device) = Route.resolve(hold.hit, screens: ids, layout: layout, neighbors: devices),
              available(device, at: hold.deadline), Panel.sessionAvailable,
              CGDisplayIsAsleep(screens[hold.hit.screen].display) == 0 else {
            glow.cancel()
            return
        }
        glow.begin(hold)
    }

    private func sample() {
        guard active else { return }
        let point = NSEvent.mouseLocation
        if needsMovement && point == previousPoint { return }
        if !needsMovement && !detector.isHolding && point == previousPoint { return }
        previousPoint = point
        needsMovement = false
        let time = ProcessInfo.processInfo.systemUptime
        let enabled = !occupied && link?.pairing != true && !menuVisible && !paused && NSApp.modalWindow == nil
            && NSEvent.pressedMouseButtons == 0
        let previous = detector.pendingHold
        let hit = detector.update(point: point, screens: screens.map(\.frame), now: time, enabled: enabled)
        scheduleDeadline()
        guard let hit, let deadline = previous?.deadline else {
            if let hold = detector.pendingHold, hold != previous { beginGlow(hold) }
            if previous != nil && !detector.isHolding { glow.cancel() }
            return
        }
        var dispatched = false
        defer { if !dispatched { glow.cancel() } }
        guard enabled, Panel.sessionAvailable else { return }
        let snapshot = screens
        refreshLayout()
        guard snapshot.map(\.id) == screens.map(\.id), snapshot.map(\.frame) == screens.map(\.frame),
              CGDisplayIsAsleep(screens[hit.screen].display) == 0 else { return }
        switch Route.resolve(hit, screens: screens.map(\.id), layout: layout, neighbors: devices) {
        case .none: return
        case .ambiguous:
            notices.show("该边缘对应多台 Mac，请在菜单中选择")
        case .target(let device):
            guard available(device, at: time) else { return }
            lastAttempt[device.id] = time
            let measured = Int(((time - deadline + detector.dwell) * 1000).rounded())
            events.notice("Dwell \(measured) ms (set \(self.dwellTime.milliseconds) ms). Screen \(hit.screen), edge \(hit.edge.rawValue, privacy: .public)")
            connect(device, mode: .automatic, origin: (screens[hit.screen].id, hit))
            dispatched = true
            glow.fire()
        }
    }

    enum Intent { case manual, automatic, check }

    func connect(_ device: Neighbor, mode: Intent, origin: (screenID: String, hit: EdgeHit)? = nil) {
        guard let link, Panel.sessionAvailable, busy.insert(device.id).inserted else { return }
        notices.clear()
        let wake = mode != .check
        latest[device.id] = "正在检查屏幕…"
        updateIcon()
        Task { @MainActor in
            defer { self.busy.remove(device.id); self.updateIcon() }
            do {
                let began = DispatchTime.now().uptimeNanoseconds
                let observation = try await link.request(device, wake: wake) {
                    Panel.sessionAvailable && (mode != .automatic || (self.active && !self.paused))
                        && self.devices.contains { $0.publicKey == device.publicKey }
                }
                let elapsed = (DispatchTime.now().uptimeNanoseconds - began) / 1_000_000
                events.notice("Direct request wake=\(wake), result=\(observation.state.rawValue, privacy: .public), elapsed=\(elapsed) ms")
                self.receivedStatus(device, observation, requested: true)
                if wake && observation.state == .woken && Panel.sessionAvailable {
                    var frame: CGRect?
                    if let origin, self.showsGlow, self.active,
                       let screen = NSScreen.screens.first(where: {
                           guard let id = $0.deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID else { return false }
                           return CGDisplayIsAsleep(id) == 0 &&
                               self.screens.contains { $0.id == origin.screenID && $0.display == id }
                       }) {
                        frame = WakePose.frame(at: origin.hit, screen: screen.frame, visible: screen.visibleFrame)
                    }
                    events.notice("Owl wake confirmed. Edge feedback: \(frame != nil)")
                    self.feedback.play(at: frame)
                }
            } catch {
                self.latest[device.id] = nil
                if error is CancellationError || !self.devices.contains(where: { $0.id == device.id }) { return }
                let detail = error.localizedDescription
                events.error("Direct request failed: \(detail, privacy: .public)")
                if mode == .automatic || !Panel.sessionAvailable { self.notices.show(detail) }
                else { self.alert("无法连接到 \(device.name)", detail) }
            }
        }
    }

    func receivedStatus(_ target: Neighbor, _ observation: Observation, requested: Bool = false) {
        guard let i = devices.firstIndex(where: { $0.id == target.id }) else { return }
        let entry = Store.prepare(devices[i], reading: observation, panels: Panel.current())
        if entry != devices[i] {
            devices[i] = entry
            Store.neighbors = devices
            if entry.manualEdge == nil && entry.positions(in: layout).isEmpty {
                notices.show("未识别到位置，请在设备下方指定触发边缘。")
            }
        }
        if requested || !busy.contains(target.id) {
            let text: String
            switch observation.state {
            case .awake: text = "屏幕已亮"
            case .asleep: text = "显示器休眠中"
            case .woken: text = "已唤醒屏幕"
            case .stillOff: text = "屏幕仍未亮"; notices.show("唤醒后仍未检测到亮屏。")
            }
            events.notice("Direct display state: \(observation.state.rawValue, privacy: .public)")
            latest[target.id] = text + " · " + Date().formatted(date: .omitted, time: .shortened)
        }
        updateIcon()
    }

    func updateIcon() {
        settingsController?.refresh()
        syncMenuDetails()
        updateStatusIcon()
    }

    private func updateArtwork() {
        NSApp.applicationIconImage = feedback.showing ? AppIdentity.awakeIcon : AppIdentity.icon
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        let success = feedback.showing && message == nil && busy.isEmpty
        item.button?.image = success ? AppIdentity.awakeStatus :
            AppIdentity.statusImage(paused: paused, busy: !busy.isEmpty, hasNotice: message != nil)
        item.button?.toolTip = message ?? (paused ? "唤邻已暂停" : "唤邻 · 停留 \(dwellTime.text) 秒唤醒附近的 Mac")
    }
}
