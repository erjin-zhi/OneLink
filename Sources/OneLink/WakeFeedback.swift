import AppKit
import LinkCore

extension AppIdentity {
    // Use the packaged icon for every pose. Only the eyelid and pupil move,
    // registered in the 1024 pt artwork's top-left coordinate space.
    private static let lightOpen = owl(eye: 1, side: 512, dark: false)
    private static let darkOpen = owl(eye: 1, side: 512, dark: true)
    static var awakeIcon: NSImage { isDark(NSApp.effectiveAppearance) ? darkOpen : lightOpen }
    static var awakeStatus: NSImage { owl(eye: 1, side: 19, dark: isDark(NSApp.effectiveAppearance)) }

    static func mark(eye: CGFloat, dark: Bool) -> NSImage {
        if eye <= 0 { return artwork(dark: dark) }
        if eye >= 1 { return dark ? darkOpen : lightOpen }
        return owl(eye: eye, side: 128, dark: dark)
    }

    private static func owl(eye p: CGFloat, side: CGFloat, dark: Bool) -> NSImage {
        let base = artwork(dark: dark)
        return NSImage(size: NSSize(width: side, height: side), flipped: true) { bounds in
            base.draw(in: bounds, from: .zero, operation: .sourceOver,
                      fraction: 1, respectFlipped: true, hints: nil)
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            cg.saveGState()
            defer { cg.restoreGState() }
            cg.scaleBy(x: side/1024, y: side/1024)
            cg.translateBy(x: 649, y: 505)
            // Feather the small area of porcelain under the resting eyelid.
            let white = NSColor(srgbRed: 0.958, green: 0.963, blue: 0.991, alpha: 1)
            cg.saveGState()
            cg.scaleBy(x: 1, y: 0.68)
            NSGradient(starting: white, ending: white.withAlphaComponent(0))?.draw(
                fromCenter: .zero, radius: 81, toCenter: .zero, radius: 99,
                options: [.drawsBeforeStartingLocation])
            cg.restoreGState()

            // Interpolate the two lids independently from a shallow smile
            // to a round eye. Keep the catchlight inside the moving lid.
            let blink = 1 - p
            let w = 68 * blink + 43 * p
            let y = -5 * blink
            let upper = 20 * blink - 44 * p
            let lower = 40 * blink + 44 * p
            let bend = 0.55 * w
            cg.move(to: CGPoint(x: -w, y: y))
            cg.addCurve(to: CGPoint(x: 0, y: upper),
                        control1: CGPoint(x: -w + 18*blink, y: y - 24*p + 16*blink),
                        control2: CGPoint(x: -bend, y: upper))
            cg.addCurve(to: CGPoint(x: w, y: y), control1: CGPoint(x: bend, y: upper),
                        control2: CGPoint(x: w - 18*blink, y: y - 24*p + 16*blink))
            cg.addCurve(to: CGPoint(x: 0, y: lower),
                        control1: CGPoint(x: w - 9*blink, y: y + 24*p + 27*blink),
                        control2: CGPoint(x: bend, y: lower))
            cg.addCurve(to: CGPoint(x: -w, y: y), control1: CGPoint(x: -bend, y: lower),
                        control2: CGPoint(x: -w + 9*blink, y: y + 24*p + 27*blink))
            cg.closePath()
            cg.clip()
            NSGradient(starting: NSColor(srgbRed: 0.08, green: 0.15, blue: 0.50, alpha: 1),
                       ending: NSColor(srgbRed: 0.10, green: 0.23, blue: 0.63, alpha: 1))?.draw(
                from: CGPoint(x: -12, y: -46), to: CGPoint(x: 12, y: 46),
                options: [.drawsBeforeStartingLocation, .drawsAfterEndingLocation])
            cg.setFillColor(white.cgColor)
            cg.fillEllipse(in: CGRect(x: 5, y: -30, width: 22, height: 22))
            return true
        }
    }
}

final class OwlMark: NSImageView {
    var eye: CGFloat = 0 {
        didSet { if eye != oldValue { redrawMark() } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        imageScaling = .scaleProportionallyUpOrDown
        image = AppIdentity.icon
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        redrawMark()
    }

    private func redrawMark() {
        image = AppIdentity.mark(eye: eye, dark: AppIdentity.isDark(effectiveAppearance))
    }
}

/// One clock shared by the settings mark and the optional edge panel.
/// No display link, polling or frame cache while the app is idle.
final class WakeFeedback {
    private var timer: Timer?
    private var panel: GlowPanel?
    var onFrame: ((CGFloat) -> Void)?
    var onChange: (() -> Void)?
    private(set) var showing = false {
        didSet { if showing != oldValue { onChange?() } }
    }
    private(set) var eye: CGFloat = 0 {
        didSet { if eye != oldValue { onFrame?(eye) } }
    }

    func play(at frame: CGRect?) {
        timer?.invalidate()
        hidePanel()
        if let frame {
            let panel = GlowPanel()
            let icon = OwlMark(frame: NSRect(origin: .zero, size: frame.size))
            panel.contentView = icon
            panel.setFrame(frame, display: false)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            self.panel = panel
        }
        showing = true
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let start = ProcessInfo.processInfo.systemUptime
        draw(WakePose(elapsed: 0, reduced: reduced))
        let clock = Timer(timeInterval: reduced ? WakePose.duration : 1.0/40, repeats: !reduced) { [weak self] timer in
            guard let self, self.timer === timer else { timer.invalidate(); return }
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            if reduced || elapsed >= WakePose.duration {
                self.cancel()
            } else {
                self.draw(WakePose(elapsed: elapsed))
            }
        }
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    private func draw(_ pose: WakePose) {
        eye = pose.eye
        (panel?.contentView as? OwlMark)?.eye = eye
        if let panel, panel.alphaValue != pose.opacity { panel.alphaValue = pose.opacity }
    }

    func hidePanel() {
        panel?.orderOut(nil)
        panel = nil
    }

    func cancel() {
        guard showing else { return }
        timer?.invalidate()
        timer = nil
        hidePanel()
        showing = false
        eye = 0
    }
}
