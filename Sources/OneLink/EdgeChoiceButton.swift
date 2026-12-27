import AppKit
import LinkCore

/// The whole row of glyph, title and disclosure indicator acts as one button.
final class EdgeChoiceButton: NSButton {
    let deviceID: UUID
    private let edge: Edge?
    private var tracking: NSTrackingArea?
    private var hovered = false { didSet { needsDisplay = true } }
    var menuOpen = false { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    init(device: Neighbor, detected: Edge?, origin: CGPoint, target: AnyObject, action: Selector) {
        deviceID = device.id
        edge = device.manualEdge ?? detected
        let text = device.manualEdge?.label ?? (detected.map { "自动 · " + $0.label } ?? "选择方向")
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        let textWidth = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        super.init(frame: CGRect(origin: origin, size: CGSize(width: textWidth + 48, height: 26)))
        self.target = target
        self.action = action
        self.font = font
        title = text
        isBordered = false
        focusRingType = .exterior
        toolTip = "选择触发边缘"
        setAccessibilityLabel("触发边缘，" + text)
        setAccessibilityHelp("展开菜单，选择方向或跟随通用控制")
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
        hovered = window.map { bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    private var bezel: NSBezierPath {
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 1.5), xRadius: 7, yRadius: 7)
    }
    override func drawFocusRingMask() { bezel.fill() }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let accent = dark ? NSColor(srgbRed: 0.40, green: 0.92, blue: 0.81, alpha: 1)
                          : NSColor(srgbRed: 0.00, green: 0.47, blue: 0.42, alpha: 1)
        let active = isEnabled && (isHighlighted || menuOpen)
        let over = isEnabled && hovered
        let shape = bezel
        NSColor.labelColor.withAlphaComponent(active ? 0.17 : over ? 0.12 : dark ? 0.075 : 0.045).setFill()
        shape.fill()
        (active ? accent.withAlphaComponent(0.7) : NSColor.labelColor.withAlphaComponent(over ? 0.28 : 0.16)).setStroke()
        shape.lineWidth = 0.65
        shape.stroke()

        // A miniature display shows the same lit edge as the wake animation.
        let icon = NSRect(x: 8, y: 8, width: 14, height: 10)
        let outline = NSBezierPath(roundedRect: icon, xRadius: 2.25, yRadius: 2.25)
        NSColor.secondaryLabelColor.setStroke()
        outline.lineWidth = 1.1
        outline.stroke()
        let mark = NSBezierPath()
        switch edge {
        case .left, .right:
            let x = edge == .left ? icon.minX : icon.maxX
            mark.move(to: NSPoint(x: x, y: icon.minY+2))
            mark.line(to: NSPoint(x: x, y: icon.maxY-2))
        case .top, .bottom:
            let y = edge == .top ? icon.minY : icon.maxY
            mark.move(to: NSPoint(x: icon.minX+2, y: y))
            mark.line(to: NSPoint(x: icon.maxX-2, y: y))
        case nil:
            mark.move(to: NSPoint(x: icon.midX-2, y: icon.midY))
            mark.line(to: NSPoint(x: icon.midX+2, y: icon.midY))
        }
        mark.lineWidth = 2.25
        mark.lineCapStyle = .round
        accent.setStroke()
        mark.stroke()

        let label = NSAttributedString(string: title, attributes: [
            .font: font ?? NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor
        ])
        label.draw(at: CGPoint(x: 28, y: floor((bounds.height-label.size().height)/2)))
        let chevron = NSBezierPath()
        let x = bounds.maxX - 11
        chevron.move(to: CGPoint(x: x-3, y: 12))
        chevron.line(to: CGPoint(x: x, y: 15))
        chevron.line(to: CGPoint(x: x+3, y: 12))
        chevron.lineWidth = 1.45
        chevron.lineJoinStyle = .round
        chevron.lineCapStyle = .round
        NSColor.secondaryLabelColor.setStroke()
        chevron.stroke()
    }
}
