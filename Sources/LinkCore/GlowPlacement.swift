import CoreGraphics
import Foundation

/// A narrow, screen-clipped window. In the artwork's coordinates the origin
/// sits under the pointer at the glass edge, with +Y pointing into the display.
public struct GlowPlacement {
    public let frame: CGRect
    public let origin: CGPoint
    public let radians: CGFloat

    public init(hit: EdgeHit, screen: CGRect) {
        let t = max(0, min(1, hit.fraction))
        let length: CGFloat = 256
        let depth: CGFloat = 80
        let anchor: CGPoint
        let rect: CGRect
        switch hit.edge {
        case .left, .right:
            let left = hit.edge == .left
            anchor = CGPoint(x: left ? screen.minX : screen.maxX, y: screen.maxY - screen.height*t)
            rect = CGRect(x: left ? anchor.x : anchor.x-depth, y: anchor.y-length/2,
                          width: depth, height: length)
            radians = left ? -.pi/2 : .pi/2
        case .bottom, .top:
            let bottom = hit.edge == .bottom
            anchor = CGPoint(x: screen.minX + screen.width*t, y: bottom ? screen.minY : screen.maxY)
            rect = CGRect(x: anchor.x-length/2, y: bottom ? anchor.y : anchor.y-depth,
                          width: length, height: depth)
            radians = bottom ? 0 : .pi
        }
        frame = screen.intersection(rect.integral)
        origin = CGPoint(x: anchor.x - frame.minX, y: anchor.y - frame.minY)
    }
}
