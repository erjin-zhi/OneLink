import AppKit
import QuartzCore
import LinkCore

/// A curved glass edge, an advancing crest, and a second refracted highlight.
/// Textures are generated once in sRGB. Core Animation moves them independently.
final class GlowArtwork {
    let root = CALayer()
    private let glass = CALayer()
    private let rim = CALayer()
    private let current = CALayer()
    private let reveal = CAGradientLayer()
    private let simple = CAShapeLayer()
    private let quiet: Bool
    private let opaque: Bool

    private enum Sheet: CaseIterable { case glass, rim, current }
    private static let images = Sheet.allCases.map { makeImage($0) }

    static func prepare() {
        DispatchQueue.global(qos: .utility).async { _ = images }
    }

    private static func makeImage(_ sheet: Sheet) -> CGImage? {
        let width = 448, height = 112
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 4 * width, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }

        // Evaluate cross-sections along the edge. The ends converge tangentially
        // into the bezel. All light, including the fine highlights, tapers to zero.
        for i in 0..<width {
            let x = (Double(i)+0.5)*2/Double(width)-1
            let falloff = max(0, 1-x*x)
            let envelope = falloff*falloff
            let profile = 20 * pow(falloff, 4.5)
            let skew = profile * (0.65 + 0.55 * sin(5.4*x+0.5))
            let tint = max(0, min(1, 0.5 + 1.4*x))
            let color = SIMD3<Double>(0.24 - 0.15*tint, 0.58+0.41*tint, 1-0.26*tint)
            let pearl = SIMD3<Double>(0.86, 1, 0.99)
            let deep = SIMD3<Double>(0.01, 0.17, 0.25)
            for j in 0..<height {
                let y = (Double(height-j)-0.5)/2
                let d = y-profile
                var rgb = SIMD3<Double>.zero
                var alpha = 0.0
                func paint(_ c: SIMD3<Double>, _ amount: Double) {
                    let a = min(1, max(0, amount * envelope))
                    rgb += (c-rgb)*a
                    alpha += (1-alpha)*a
                }
                func soft(_ distance: Double, _ radius: Double) -> Double {
                    let v = distance/radius
                    return exp(-v*v)
                }
                switch sheet {
                case .glass:
                    paint(color, 0.36*soft(y, 25))
                    paint(deep, 0.44*soft(d+3.4, 5))
                    paint(color, 0.28*soft(d, 2.3))
                    paint(color, 0.75*soft(y, 4.2))
                    paint(pearl, 0.5*soft(y, 1))
                case .rim:
                    paint(color, 0.46*soft(d, 7.4))
                    paint(color, 0.86*soft(d+1.2, 2.6))
                    paint(pearl, 0.98*soft(d, 0.77))
                    paint(deep, 0.14*soft(d-1.4, 0.8))
                case .current:
                    let u = y-skew
                    paint(color, 0.58*soft(u, 5))
                    paint(color, 0.86*soft(u-0.8, 1.45))
                    paint(pearl, 0.80*soft(u, 0.62))
                }
                if sheet == .rim {
                    let a = min(1, y/4)
                    let taper = a*a*(3-2*a)
                    rgb *= taper
                    alpha *= taper
                }
                let k = (j*width+i)*4
                data[k] = UInt8(rgb.x*255+0.5)
                data[k+1] = UInt8(rgb.y*255+0.5)
                data[k+2] = UInt8(rgb.z*255+0.5)
                data[k+3] = UInt8(alpha*255+0.5)
            }
        }
        return ctx.makeImage()
    }

    init(placement: GlowPlacement, quiet: Bool, opaque: Bool) {
        self.quiet = quiet
        self.opaque = opaque
        root.bounds = CGRect(x: -128, y: 0, width: 256, height: 80)
        root.anchorPoint = CGPoint(x: 0.5, y: 0)
        root.position = placement.origin
        root.setAffineTransform(CGAffineTransform(rotationAngle: placement.radians))
        if opaque {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: -74, y: 0))
            path.addCurve(to: CGPoint(x: 0, y: 12), control1: CGPoint(x: -32, y: 0), control2: CGPoint(x: -26, y: 12))
            path.addCurve(to: CGPoint(x: 74, y: 0), control1: CGPoint(x: 26, y: 12), control2: CGPoint(x: 32, y: 0))
            simple.path = path
            simple.lineWidth = 2.5
            simple.fillColor = nil
            simple.strokeColor = CGColor(srgbRed: 0.04, green: 0.81, blue: 0.71, alpha: 1)
            root.addSublayer(simple)
            return
        }
        for (layer, image) in zip([glass, rim, current], Self.images) {
            layer.contents = image
            layer.anchorPoint = CGPoint(x: 0.5, y: 0)
            layer.contentsScale = 2
            if layer !== current || !quiet { root.addSublayer(layer) }
        }
        let white = CGColor(gray: 1, alpha: 1)
        let clear = CGColor(gray: 1, alpha: 0)
        reveal.colors = [clear, white, white, clear]
        reveal.startPoint = CGPoint(x: 0, y: 0.5)
        reveal.endPoint = CGPoint(x: 1, y: 0.5)
        reveal.anchorPoint = .zero
        rim.mask = reveal
    }

    private var progress: CGFloat = 0
    func pose(progress p: CGFloat, release r: CGFloat = 0, duration: TimeInterval = 0) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let from = progress
        progress = p
        let steps = duration > 0 ? 16 : 0
        func motion(_ layer: CALayer, _ key: String, _ value: (CGFloat, CGFloat) -> Any) {
            let final = value(p,r)
            layer.setValue(final, forKeyPath: key)
            guard steps > 0 else { return }
            let animation = CAKeyframeAnimation(keyPath: key)
            animation.values = (0...steps).map { i in
                let t = CGFloat(i)/CGFloat(steps)
                return value(from + (p-from)*t, r*t)
            }
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: r > 0 ? .easeOut : .linear)
            layer.add(animation, forKey: key)
        }

        motion(root, "opacity") { _, u in 1-u*u }
        if opaque {
            motion(simple, "strokeStart") { t, _ in 0.47*(1-t) }
            motion(simple, "strokeEnd") { t, _ in 0.53+0.47*t }
            return
        }
        func size(_ t: CGFloat, _ u: CGFloat) -> NSValue {
            let width = quiet ? 180 : 136 + 78*t + 32*u
            let depth = quiet ? 34 : 20 + 36*t + 18*u
            return NSValue(size: CGSize(width: width, height: depth))
        }
        motion(glass, "bounds.size") { t, u in size(t, -u*0.9) }
        motion(glass, "opacity") { t, u in (0.52+0.45*t)*(1-u) }
        motion(rim, "bounds.size", size)
        motion(reveal, "bounds.size", size)
        motion(reveal, "locations") { t, _ in
            let a = 0.035+0.455*t
            return [max(0,0.43-a),0.53-a,0.47+a,min(1,0.57+a)].map { NSNumber(value: Double($0)) }
        }
        guard !quiet else { return }
        motion(rim, "position.y") { _, u in 22*u*u }
        motion(current, "opacity") { t, u in (0.42 + 0.4*t)*(1-u) }
        motion(current, "position.x") { t, _ in -21 + 34*t }
        motion(current, "bounds.size") { t, u in
            NSValue(size: CGSize(width: 105+90*t+14*u, height: 12+46*t-38*u))
        }
    }
}
