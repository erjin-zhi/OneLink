import CoreGraphics
import Foundation

public enum Edge: String, CaseIterable, Codable, Sendable {
    case left, right, top, bottom
}

public struct EdgeHit: Equatable {
    public let screen: Int
    public let edge: Edge
    /// AppKit screen coordinates, normalized left to right or top to bottom.
    public let fraction: Double

    public init(screen: Int, edge: Edge, fraction: Double) {
        self.screen = screen
        self.edge = edge
        self.fraction = fraction
    }
}

/// The first eligible sample and the detector's own activation deadline.
/// Small cursor movements leave this snapshot unchanged.
public struct EdgeHold: Equatable {
    public let hit: EdgeHit
    public let frame: CGRect
    public let start: TimeInterval
    public let deadline: TimeInterval

    public func progress(at time: TimeInterval) -> Double {
        guard time > start else { return 0 }
        guard time < deadline else { return 1 }
        return (time - start) / (deadline - start)
    }
}

/// Pass the full NSScreen frames and a monotonic clock on every sample,
/// including samples when a drag or menu temporarily disables activation.
public struct EdgeDetector {
    private var anchor = CGPoint.zero
    private var blockedUntilExit = false

    /// Only a pending hold needs another sample when the pointer is stationary.
    public private(set) var pendingHold: EdgeHold?
    public var isHolding: Bool { pendingHold != nil }
    public var pendingDeadline: TimeInterval? { pendingHold?.deadline }
    public let dwell: TimeInterval

    public init(dwell: TimeInterval = DwellTime.standard.seconds) {
        self.dwell = dwell.isFinite && dwell > 0 ? dwell : DwellTime.standard.seconds
    }

    public mutating func update(point: CGPoint, screens: [CGRect], now: TimeInterval,
                                enabled: Bool) -> EdgeHit? {
        guard let hit = Self.locate(point, screens: screens) else {
            pendingHold = nil
            blockedUntilExit = false
            return nil
        }
        // Finishing a drag at the edge must not wake a Mac on mouse-up.
        if !enabled {
            pendingHold = nil
            blockedUntilExit = true
        }
        guard !blockedUntilExit else { return nil }
        let frame = screens[hit.screen]
        guard let current = pendingHold, current.hit.screen == hit.screen, current.frame == frame,
              current.hit.edge == hit.edge, now >= current.start,
              abs(anchor.x - point.x) <= 4, abs(anchor.y - point.y) <= 4 else {
            anchor = point
            pendingHold = EdgeHold(hit: hit, frame: frame, start: now, deadline: now + dwell)
            return nil
        }
        guard now >= current.deadline else { return nil }
        pendingHold = nil
        blockedUntilExit = true
        return hit
    }

    private static func locate(_ point: CGPoint, screens: [CGRect]) -> EdgeHit? {
        let x = point.x, y = point.y
        for (index, frame) in screens.enumerated() {
            guard !frame.isEmpty, x >= frame.minX, x <= frame.maxX,
                  y >= frame.minY, y <= frame.maxY else { continue }

            let left = x - frame.minX, right = frame.maxX - x
            let top = frame.maxY - y, bottom = y - frame.minY
            let edge: Edge
            let outside: CGPoint
            let fraction: CGFloat
            // Ignore hot corners and sample just beyond the physical edge.
            // Partial overlaps block only the shared stretch of a seam.
            if min(left, right) <= 2, min(top, bottom) >= 8 {
                edge = left < right ? .left : .right
                outside = CGPoint(x: edge == .left ? frame.minX - 0.5 : frame.maxX + 0.5, y: y)
                fraction = top / frame.height
            } else if min(top, bottom) <= 2, min(left, right) >= 8 {
                edge = top < bottom ? .top : .bottom
                outside = CGPoint(x: x, y: edge == .top ? frame.maxY + 0.5 : frame.minY - 0.5)
                fraction = left / frame.width
            } else {
                continue
            }
            guard !screens.contains(where: { $0.contains(outside) }) else { return nil }
            return EdgeHit(screen: index, edge: edge, fraction: Double(fraction))
        }
        return nil
    }
}
