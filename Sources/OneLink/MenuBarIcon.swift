import AppKit
import LinkCore

extension MenuIconStyle {
    var label: String { self == .owl ? "猫头鹰" : "经典双屏" }

    @MainActor var preview: NSImage? {
        self == .owl ? MenuBarIcon.owl(.wink) : AppIdentity.statusImage(paused: false, busy: false, hasNotice: false)
    }
}

/// Keep every owl on the same 20 × 18 canvas so the menu never shifts during a blink.
/// Template cutouts let the system choose the foreground for the active menu bar.
@MainActor final class MenuBarIcon {
    enum Face: CaseIterable { case wink, blink, attentive, looking, asleep, notice, awake }
    private static let images = Dictionary(uniqueKeysWithValues: Face.allCases.map { ($0, draw($0)) })
    private var timer: Timer?
    private var click: Face?

    static func owl(_ face: Face) -> NSImage? { images[face] }

    func react(_ refresh: @escaping @MainActor () -> Void) {
        cancel()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { refresh(); return }
        click = .blink
        refresh()
        let clock = Timer(timeInterval: 0.09, repeats: true) { [weak self] clock in
            MainActor.assumeIsolated {
                guard let self, clock === self.timer else { clock.invalidate(); return }
                // A cold menu may delay the first tick. Give the second frame
                // its own display time even when menu layout took a while.
                if self.click == .blink {
                    self.click = .attentive
                    clock.fireDate = Date(timeIntervalSinceNow: 0.25)
                } else {
                    self.cancel()
                }
                refresh()
            }
        }
        timer = clock
        // The menu's nested event loop must see the blink before the user makes a choice.
        RunLoop.main.add(clock, forMode: .common)
        RunLoop.main.add(clock, forMode: .eventTracking)
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        click = nil
    }

    func image(style: MenuIconStyle, paused: Bool, busy: Bool, notice: Bool, awake: Bool) -> NSImage? {
        if style == .classic {
            if awake && !busy && !notice { return AppIdentity.awakeStatus }
            return AppIdentity.statusImage(paused: paused, busy: busy, hasNotice: notice)
        }
        if let click { return Self.owl(click) }
        if busy { return Self.owl(.looking) }
        if awake { return Self.owl(.awake) }
        if notice { return Self.owl(.notice) }
        return Self.owl(paused ? .asleep : .wink)
    }

    private static func draw(_ face: Face) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: true) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.saveGState()
            defer { c.restoreGState() }
            c.setFillColor(NSColor.black.cgColor)
            c.setStrokeColor(NSColor.black.cgColor)
            c.setLineCap(.round)
            if face == .blink { c.translateBy(x: 0, y: 1) }
            if face == .awake { c.translateBy(x: 0, y: -0.9) }

            // Two swept ear tufts, a low brow in the middle and a rounded chin,
            // echoing the silhouette and asymmetrical eyes in OneLink.png.
            c.move(to: CGPoint(x: 10, y: 4.1))
            c.addCurve(to: CGPoint(x: 2.1, y: 1.4), control1: CGPoint(x: 7.4, y: 3), control2: CGPoint(x: 4.2, y: 3.8))
            c.addQuadCurve(to: CGPoint(x: 1.6, y: 1.6), control: CGPoint(x: 1.7, y: 1))
            c.addQuadCurve(to: CGPoint(x: 1.7, y: 5.3), control: CGPoint(x: 1.1, y: 3.5))
            c.addCurve(to: CGPoint(x: 10, y: 16.6), control1: CGPoint(x: -1.3, y: 11.7), control2: CGPoint(x: 4.1, y: 16.6))
            c.addCurve(to: CGPoint(x: 18.3, y: 5.3), control1: CGPoint(x: 15.9, y: 16.6), control2: CGPoint(x: 21.3, y: 11.7))
            c.addQuadCurve(to: CGPoint(x: 18.4, y: 1.6), control: CGPoint(x: 18.9, y: 3.5))
            c.addQuadCurve(to: CGPoint(x: 17.9, y: 1.4), control: CGPoint(x: 18.3, y: 1))
            c.addCurve(to: CGPoint(x: 10, y: 4.1), control1: CGPoint(x: 15.8, y: 3.8), control2: CGPoint(x: 12.6, y: 3))
            c.fillPath()
            c.setBlendMode(.clear)
            for x: CGFloat in [6, 14] {
                c.fillEllipse(in: CGRect(x: x - 3.45, y: 5.25, width: 6.9, height: 6.45))
            }
            c.move(to: CGPoint(x: 8.7, y: 11.65))
            c.addLine(to: CGPoint(x: 11.3, y: 11.65))
            c.addLine(to: CGPoint(x: 10, y: 13.7))
            c.fillPath()
            c.setBlendMode(.normal)
            for x: CGFloat in [6, 14] {
                if face == .blink || face == .asleep || (face == .wink && x > 10) {
                    c.setLineWidth(1.35)
                    c.move(to: CGPoint(x: x - 1.65, y: 8.25))
                    c.addQuadCurve(to: CGPoint(x: x + 1.65, y: 8.25), control: CGPoint(x: x, y: 10.25))
                    c.strokePath()
                } else if face == .notice && x > 10 {
                    c.setLineWidth(1.45)
                    c.move(to: CGPoint(x: x, y: 6.7))
                    c.addLine(to: CGPoint(x: x, y: 8.3))
                    c.strokePath()
                    c.fillEllipse(in: CGRect(x: x - 0.72, y: 9.35, width: 1.44, height: 1.44))
                } else {
                    let offset: CGFloat = face == .looking ? 1.2 : 0
                    let radius: CGFloat = face == .awake ? 1.95 : 1.6
                    c.fillEllipse(in: CGRect(x: x + offset - radius, y: 8.5 - radius, width: radius * 2, height: radius * 2))
                }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "唤邻猫头鹰"
        return image
    }
}
