import AppKit
import QuartzCore
import LinkCore

final class GlowPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let canvas = NSView()
        canvas.layer = CALayer()
        canvas.wantsLayer = true
        canvas.layer?.masksToBounds = true
        canvas.setAccessibilityElement(false)
        contentView = canvas
    }

    // The placement is clipped to the full screen, including the menu-bar strip.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class EdgeGlow {
    private var panel: GlowPanel?
    private var artwork: GlowArtwork?
    private var cleanup: Timer?
    private var reduced = false

    func begin(_ hold: EdgeHold) {
        let scene = show(GlowPlacement(hit: hold.hit, screen: hold.frame))
        let now = ProcessInfo.processInfo.systemUptime
        scene.pose(progress: hold.progress(at: now))
        scene.pose(progress: 1, duration: max(0, hold.deadline - now))
    }

    /// Settings previews have no path to the detector, cooldown or network.
    func preview(placement: GlowPlacement, duration: TimeInterval) {
        let scene = show(placement)
        scene.pose(progress: 0)
        scene.pose(progress: 1, duration: duration)
        schedule(after: duration) { $0.fire() }
    }

    private func show(_ placement: GlowPlacement) -> GlowArtwork {
        cleanup?.invalidate()
        cleanup = nil
        let window = panel ?? GlowPanel()
        panel = window
        let preferences = NSWorkspace.shared
        reduced = preferences.accessibilityDisplayShouldReduceMotion
        let scene = GlowArtwork(placement: placement, quiet: reduced,
                                opaque: preferences.accessibilityDisplayShouldReduceTransparency)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        artwork?.root.removeFromSuperlayer()
        artwork = scene
        window.setFrame(placement.frame, display: false)
        window.contentView?.layer?.addSublayer(scene.root)
        CATransaction.commit()
        if !window.isVisible { window.orderFrontRegardless() }
        return scene
    }

    func fire() {
        guard let artwork else { return }
        let duration: TimeInterval = reduced ? 0.15 : 0.34
        artwork.pose(progress: 1, release: 1, duration: duration)
        schedule(after: duration) { $0.cancel() }
    }

    func cancel() {
        cleanup?.invalidate()
        cleanup = nil
        artwork?.root.removeFromSuperlayer()
        artwork = nil
        panel?.orderOut(nil)
    }

    private func schedule(after duration: TimeInterval, action: @escaping (EdgeGlow) -> Void) {
        cleanup?.invalidate()
        let timer = Timer(timeInterval: duration, repeats: false) { [weak self] timer in
            guard let self, self.cleanup === timer else { return }
            self.cleanup = nil
            action(self)
        }
        cleanup = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
