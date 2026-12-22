import CFastdive
import CoreGraphics

/// Draws the mascot: a white ball with two dark eyes on its surface. The eyes are placed on a
/// real sphere, so they bend and narrow as it turns. Down is positive.
public enum Ball {
    public static let ink = CGColor(srgbRed: 0.094, green: 0.094, blue: 0.098, alpha: 1)

    private struct Point { var x, y, z: Double }

    /// The eyes on a ball with a radius of 1.
    public static func eyes(_ pose: FdPose) -> CGPath {
        let path = CGMutablePath()
        // The ball's own directions: forward, right and down.
        let f = unit(Point(x: Double(pose.look_x) * 0.42, y: Double(pose.look_y) * 0.42, z: 1))
        let r = unit(Point(x: f.z, y: 0, z: -f.x))
        let d = Point(x: f.y * r.z - f.z * r.y, y: f.z * r.x - f.x * r.z, z: f.x * r.y - f.y * r.x)
        let (lean, turn) = (cos(Double(pose.tilt)), sin(Double(pose.tilt)))
        func place(_ u: Double, _ v: Double) -> CGPoint {
            let (a, b) = (u * lean - v * turn, u * turn + v * lean)
            let p = unit(Point(x: f.x + a * r.x + b * d.x, y: f.y + a * r.y + b * d.y, z: f.z + a * r.z + b * d.z))
            return CGPoint(x: p.x, y: p.y)
        }
        let open = max(Double(pose.eyes), 0)
        let joy = min(max(Double(pose.joy), 0), 1)
        let thick = 0.135 - 0.07 * joy
        let lid = max(open, 0.28)
        for side in [-1.0, 1.0] {
            // Each eye is a thick line: upright, or bent like a smile.
            for step in 0...20 {
                let t = Double(step) / 10 - 1
                let u = side * 0.31 + 0.17 * t * joy
                let v = 0.17 * t * open * (1 - joy) + (0.05 - 0.14 * (1 - t * t)) * joy
                path.addLines(between: (0..<24).map { i in
                    let angle = Double(i) / 12 * .pi
                    return place(u + thick * cos(angle), v + thick * sin(angle) * lid)
                })
                path.closeSubpath()
            }
        }
        return path
    }

    public static func draw(_ pose: FdPose, in c: CGContext, center: CGPoint, radius: CGFloat, shadow: Bool = true) {
        let radius = radius * CGFloat(pose.size)
        let round = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        if shadow {
            c.saveGState()
            c.setShadow(offset: CGSize(width: 0, height: -radius * 0.08), blur: radius * 0.3, color: CGColor(gray: 0, alpha: 0.38))
            c.setFillColor(CGColor(gray: 0.85, alpha: 1))
            c.fillEllipse(in: round)
            c.restoreGState()
        }
        c.saveGState()
        c.addEllipse(in: round)
        c.clip()
        // The light comes from above, and moves a little with the face.
        let light = CGPoint(x: center.x + radius * (0.12 + 0.1 * CGFloat(pose.look_x)), y: center.y - radius * (0.36 - 0.06 * CGFloat(pose.look_y)))
        let shades = [(1.0, 0.0), (0.985, 0.38), (0.90, 0.72), (0.76, 1.0)]
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: shades.map { CGColor(srgbRed: $0.0, green: $0.0, blue: $0.0, alpha: 1) } as CFArray, locations: shades.map { CGFloat($0.1) })!
        c.drawRadialGradient(gradient, startCenter: light, startRadius: 0, endCenter: light, endRadius: radius * 1.5, options: .drawsAfterEndLocation)
        c.translateBy(x: center.x, y: center.y)
        c.scaleBy(x: radius, y: radius)
        c.addPath(eyes(pose))
        c.setFillColor(ink)
        c.fillPath()
        c.restoreGState()
    }

    private static func unit(_ p: Point) -> Point {
        let length = (p.x * p.x + p.y * p.y + p.z * p.z).squareRoot()
        return Point(x: p.x / length, y: p.y / length, z: p.z / length)
    }
}
