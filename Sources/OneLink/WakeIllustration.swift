import AppKit
import LinkCore

extension Edge {
    var guideSide: String {
        switch self {
        case .left: return "左"
        case .right: return "右"
        case .top: return "上"
        case .bottom: return "下"
        }
    }

    var vertical: Bool { self == .top || self == .bottom }
}

/// Pure illustration. Never synthesizes HID events or calls a remote service.
final class WakeIllustration: NSView {
    override var isFlipped: Bool { true }
    var elapsed: Double = 0 { didSet { needsDisplay = true } }
    var demo: GuideDemo {
        didSet {
            elapsed = 0
            updateDescription()
        }
    }
    let showsGlow: Bool
    init(demo: GuideDemo, showsGlow: Bool) {
        self.demo = demo
        self.showsGlow = showsGlow
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        updateDescription()
    }
    required init?(coder: NSCoder) { nil }
    private func updateDescription() {
        let prefix = demo.edge == nil ? "示例。" : ""
        setAccessibilityLabel(
            prefix + "将鼠标移到屏幕" + demo.displayEdge.guideSide + "边缘，停留 " + demo.secondsText + " 秒，请求点亮另一台 Mac 的屏幕。")
    }
    private var dark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    private var mint: NSColor { tone(dark ? 0x70ebd6 : 0x007465) }
    private func tone(_ rgb: Int, _ opacity: Double = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: opacity)
    }
    private func shape(_ rect: CGRect, _ radius: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    }
    private func fill(_ rect: CGRect, _ radius: CGFloat, _ color: NSColor) {
        color.setFill()
        shape(rect, radius).fill()
    }
    private func shade(_ rect: CGRect, _ radius: CGFloat, _ colors: [Int], _ angle: CGFloat = 90) {
        NSGradient(colors: colors.map { tone($0) })?.draw(in: shape(rect, radius), angle: angle)
    }
    private func glow(_ center: CGPoint, _ size: CGSize, _ rgb: Int, _ alpha: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.translateBy(x: center.x, y: center.y)
        ctx.scaleBy(x: size.width, y: size.height)
        NSGradient(starting: tone(rgb, alpha), ending: tone(rgb, 0))?.draw(
            fromCenter: .zero, radius: 0, toCenter: .zero, radius: 1, options: [])
    }
    private func progress(_ start: Double, _ length: Double) -> Double {
        min(1, max(0, (elapsed - start) / length))
    }
    private func eased(_ p: Double) -> Double { p * p * (3 - 2 * p) }

    private func wallpaper(_ rect: CGRect, sunrise: Bool) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        shape(rect, 4).addClip()
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: rect.width / 160, y: rect.height / 96)
        let r = CGRect(x: 0, y: 0, width: 160, height: 96)
        shade(r, 0, sunrise ? [0x7b8acd, 0xffbea2, 0xffde99] : [0x245684, 0x5cb5c6, 0xc1fae6])
        if sunrise {
            glow(CGPoint(x: 95, y: 46), CGSize(width: 62, height: 60), 0xffcf82, 0.97)
            fill(CGRect(x: 83, y: 33, width: 24, height: 24), 12, tone(0xfff7d9))
        } else {
            glow(CGPoint(x: 29, y: 42), CGSize(width: 91, height: 74), 0x9df4e9, 0.84)
        }
        let colors =
            sunrise
            ? [[0xf29575, 0xe06e51], [0xac535d, 0x8b426b], [0x503d69, 0x383250], [0x2d2b49, 0x22253f]]
            : [[0x56abbb, 0x328ea2], [0x247993, 0x216986], [0x194c72, 0x123a62], [0x122e51, 0x0a203f]]
        let curves: [[CGFloat]] = [
            [56, 26, 32, 40, 34, 70, 46, 113, 66, 124, 34, 160, 30],
            [44, 28, 48, 40, 67, 88, 59, 117, 54, 130, 39, 160, 48],
            [70, 48, 88, 75, 64, 103, 63, 129, 62, 147, 65, 160, 57],
            [61, 39, 62, 56, 86, 96, 81, 116, 78, 145, 73, 160, 78],
        ]
        if !sunrise {
            ctx.translateBy(x: 160, y: 0)
            ctx.scaleBy(x: -1, y: 1)
        }
        for (i, a) in curves.enumerated() {
            let p = NSBezierPath()
            p.move(to: CGPoint(x: 0, y: a[0]))
            for j in [1, 7] {
                p.curve(
                    to: CGPoint(x: a[j + 4], y: a[j + 5]), controlPoint1: CGPoint(x: a[j], y: a[j + 1]),
                    controlPoint2: CGPoint(x: a[j + 2], y: a[j + 3]))
            }
            p.line(to: CGPoint(x: 160, y: 96))
            p.line(to: CGPoint(x: 0, y: 96))
            p.close()
            NSGradient(colors: colors[i].map { tone($0) })?.draw(in: p, angle: 90)
        }
    }
    private func monitor(_ frame: CGRect, laptop: Bool, power: Double) {
        let rim = frame.insetBy(dx: -5, dy: -5)
        glow(CGPoint(x: frame.midX, y: 147), CGSize(width: laptop ? 104 : 79, height: 7), 0x020b19, dark ? 0.52 : 0.17)
        if !laptop {
            let stand = NSBezierPath()
            stand.move(to: CGPoint(x: frame.midX - 10, y: 118))
            stand.line(to: CGPoint(x: frame.midX + 10, y: 118))
            stand.line(to: CGPoint(x: frame.midX + 13, y: 145))
            stand.line(to: CGPoint(x: frame.midX - 13, y: 145))
            stand.close()
            NSGradient(colors: [tone(0x4f5964), tone(0x9ba6ad), tone(0xe4e7ea)])?.draw(in: stand, angle: 90)
            shade(CGRect(x: frame.midX - 24, y: 144, width: 48, height: 3.5), 1.6, [0xeaeff1, 0x828c96])
        }
        shade(rim.insetBy(dx: -1, dy: -1), 8, [0xd9e1e6, 0x86949f, 0x5a6872])
        fill(rim, 7, tone(0x101418))
        shade(frame, 4, [0x263540, 0x11191f, 0x10161e], 45)
        if power > 0 {
            let ctx = NSGraphicsContext.current!.cgContext
            ctx.saveGState()
            ctx.setAlpha(power)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            wallpaper(frame, sunrise: !laptop)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
        if laptop {
            fill(CGRect(x: frame.midX - 8, y: frame.minY - 1, width: 16, height: 4.5), 1.6, tone(0x101418))
            let base = CGRect(x: frame.minX - 16, y: 141, width: frame.width + 32, height: 6)
            shade(base, 3, [0xe3eaee, 0xb1bbc4, 0x687782])
            fill(CGRect(x: frame.midX - 14, y: 141, width: 28, height: 2.4), 1.2, tone(0x717c86))
        } else {
            fill(
                CGRect(x: frame.midX - 0.9, y: frame.maxY + 1.6, width: 1.8, height: 1.8), 0.9,
                tone(0xe7f2ee, 0.46 + 0.53 * power))
        }
    }

    private func pointer(_ point: CGPoint) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.translateBy(x: point.x, y: point.y)
        ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 2, color: tone(0x000000, 0.65).cgColor)
        let path = NSBezierPath()
        path.move(to: .zero)
        for (x, y) in [(0.4, 21.0), (5.7, 16.2), (9.4, 24.2), (13.7, 22.1), (10.1, 14.4), (17.7, 14.1)] {
            path.line(to: CGPoint(x: x, y: y))
        }
        path.close()
        path.lineJoinStyle = .round
        tone(0x0d1117).setFill()
        path.fill()
        NSColor.white.setStroke()
        path.lineWidth = 1.6
        path.stroke()
    }

    // Shift the devices independently. Their screens stay upright in every layout.
    private func device(at origin: CGPoint, laptop: Bool, scale: CGFloat, power: Double) {
        let rect =
            laptop
            ? CGRect(x: 45, y: 47, width: 144, height: 90)
            : CGRect(x: 265, y: 27, width: 154, height: 93)
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        glow(
            CGPoint(x: rect.midX, y: rect.midY), CGSize(width: 132, height: 94),
            laptop ? 0x53dccb : 0xff9261, power * (laptop ? 0.13 : 0.20))
        monitor(rect, laptop: laptop, power: power)
        ctx.restoreGState()
    }

    // Only the signal and edge highlight rotate around the point of contact.
    private func signal(edge: Edge, contact: CGPoint, hold: Double, send: Double, power: Double) {
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: contact.x, y: contact.y)
        switch edge {
        case .right: break
        case .left: ctx.rotate(by: .pi)
        case .top: ctx.rotate(by: -.pi / 2)
        case .bottom: ctx.rotate(by: .pi / 2)
        }
        for i in 0..<3 {
            let distance: CGFloat
            switch edge {
            case .right, .left: distance = 23 + CGFloat(i) * 13
            case .top: distance = 12 + CGFloat(i) * 9
            case .bottom: distance = 29 + CGFloat(i) * 7.5
            }
            let side: CGFloat = edge.vertical ? 4.5 : 6
            let arrow = NSBezierPath()
            arrow.move(to: CGPoint(x: distance, y: -side))
            arrow.line(to: CGPoint(x: distance + side, y: 0))
            arrow.line(to: CGPoint(x: distance, y: side))
            arrow.lineCapStyle = .round
            arrow.lineJoinStyle = .round
            arrow.lineWidth = edge.vertical ? 2 : 2.4
            let lit = max(0, 1 - abs(send * 4 - 0.9 - Double(i)))
            mint.withAlphaComponent(0.28 + lit * 0.7 + power * 0.48).setStroke()
            arrow.stroke()
        }
        guard showsGlow && hold > 0 else { return }
        let reach = 5 + (edge.vertical ? 20 : 29) * hold
        let light = 1 - 0.56 * send
        glow(.zero, CGSize(width: 16 + 10 * hold, height: reach + 15), 0x16ffdf, 0.62 * light)
        let streak = NSBezierPath()
        streak.move(to: CGPoint(x: 0, y: -reach))
        streak.curve(
            to: CGPoint(x: 0, y: reach), controlPoint1: CGPoint(x: -5 * hold, y: -6),
            controlPoint2: CGPoint(x: -5 * hold, y: 6))
        streak.lineWidth = 2.1
        tone(0xbefff1, light).setStroke()
        streak.stroke()
    }

    override func draw(_ dirtyRect: NSRect) {
        let edge = demo.displayEdge
        let trigger = demo.trigger
        let remaining = 1 - eased(progress(0.18, demo.arrival - 0.18))
        let hold = demo.holdProgress(at: elapsed)
        let send = eased(progress(trigger, 0.36))
        let power = eased(progress(trigger + 0.31, 0.53))
        let scene = bounds.insetBy(dx: 0.5, dy: 0.5)
        NSGraphicsContext.saveGraphicsState()
        shape(scene, 16).addClip()
        shade(scene, 16, dark ? [0x191f26, 0x1d2930] : [0xe9f0f6, 0xdde9ed])

        let local: CGPoint
        let remote: CGPoint
        let contact: CGPoint
        let start: CGPoint
        switch edge {
        case .right, .left:
            let right = edge == .right
            local = CGPoint(x: right ? 45 : 271, y: 47)
            remote = CGPoint(x: right ? 265 : 41, y: 27)
            contact = CGPoint(x: local.x + (right ? 143 : 1), y: 83)
            start = CGPoint(x: right ? -90 : 90, y: 22)
        case .top, .bottom:
            let top = edge == .top
            local = CGPoint(x: 169.5, y: top ? 157 : 21)
            remote = CGPoint(x: 165.5, y: top ? 17 : 154)
            contact = CGPoint(x: 262, y: local.y + (top ? 1 : 75))
            start = CGPoint(x: -28, y: top ? 49 : -52)
        }
        let scale: CGFloat = edge.vertical ? 0.84 : 1
        device(at: local, laptop: true, scale: scale, power: 1)
        device(at: remote, laptop: false, scale: scale, power: power)
        signal(edge: edge, contact: contact, hold: hold, send: send, power: power)
        let dx = edge.vertical ? remaining * remaining : remaining
        let dy = edge.vertical ? remaining : remaining * remaining
        pointer(CGPoint(x: contact.x + start.x * dx, y: contact.y + start.y * dy))
        NSGraphicsContext.restoreGraphicsState()
        let phase = elapsed < demo.arrival ? 0 : elapsed < trigger + 0.3 ? 1 : 2
        let titles = ["移到\(edge.guideSide)边缘", "停留 \(demo.secondsText) 秒", "另一台 Mac 亮屏"]
        let baseline = bounds.maxY - 30
        for (i, center) in [77.0, 212.5, 367.0].enumerated() {
            let textWidth = (titles[i] as NSString).size(withAttributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium)
            ]).width
            let x = (center - (textWidth + 25) / 2).rounded()
            let active = i == phase
            let color = active ? mint : NSColor.secondaryLabelColor
            let ring = NSRect(x: x, y: baseline - 9, width: 18, height: 18)
            fill(ring, 9, color.withAlphaComponent(active ? 0.18 : 0.10))
            if i == 1 && active {
                let p = NSBezierPath()
                p.appendArc(
                    withCenter: CGPoint(x: x + 9, y: baseline), radius: 9, startAngle: -90, endAngle: -90 + hold * 360,
                    clockwise: false)
                p.lineWidth = 1.65
                p.lineCapStyle = .round
                mint.setStroke()
                p.stroke()
            }
            let number = NSAttributedString(
                string: "\(i+1)",
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: color,
                ])
            number.draw(at: CGPoint(x: x + 9 - number.size().width / 2, y: baseline - number.size().height / 2))
            let label = NSAttributedString(
                string: titles[i],
                attributes: [
                    .font: NSFont.systemFont(ofSize: 13, weight: .medium),
                    .foregroundColor: active ? mint : NSColor.labelColor,
                ])
            label.draw(at: CGPoint(x: x + 25, y: baseline - label.size().height / 2))
        }
        for x in [147.0, 278.0] {
            fill(CGRect(x: x, y: baseline - 6, width: 0.8, height: 12), 0.4, NSColor.separatorColor)
        }
        NSColor.separatorColor.withAlphaComponent(0.26).setStroke()
        let border = shape(scene, 16)
        border.lineWidth = 0.8
        border.stroke()
    }
}
