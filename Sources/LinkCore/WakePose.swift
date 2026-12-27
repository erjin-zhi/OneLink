import Foundation
import CoreGraphics

/// The same short wink in the app and in the local guide. All times are
/// relative to confirmation of a dark-to-lit transition, not to dispatch.
public struct WakePose {
    public static let duration: TimeInterval = 1.65
    public let eye: CGFloat
    public let opacity: CGFloat

    public init(elapsed t: TimeInterval, reduced: Bool = false) {
        guard t >= 0, t < Self.duration else {
            eye = 0
            opacity = 0
            return
        }
        func ease(_ p: Double) -> CGFloat {
            let x = min(1, max(0, p))
            return x*x*(3 - 2*x)
        }
        let remaining = Self.duration - t
        eye = reduced ? 1 : min(ease((t - 0.14)/0.22), ease((remaining - 0.19)/0.19))
        opacity = reduced ? 1 : min(ease(t/0.13), ease(remaining/0.18))
    }

    /// Keep the mark upright on every edge, off the pointer and inside
    /// the visible work area, even next to the menu bar or a second screen.
    public static func frame(at hit: EdgeHit, screen: CGRect, visible: CGRect) -> CGRect {
        let placement = GlowPlacement(hit: hit, screen: screen)
        var center = CGPoint(x: placement.frame.minX + placement.origin.x,
                             y: placement.frame.minY + placement.origin.y)
        switch hit.edge {
        case .left: center.x += 46
        case .right: center.x -= 46
        case .bottom: center.y += 46
        case .top: center.y -= 46
        }
        let side = min(68, visible.width, visible.height)
        return CGRect(x: max(visible.minX, min(visible.maxX - side, (center.x - side/2).rounded())),
                      y: max(visible.minY, min(visible.maxY - side, (center.y - side/2).rounded())),
                      width: side, height: side)
    }
}
