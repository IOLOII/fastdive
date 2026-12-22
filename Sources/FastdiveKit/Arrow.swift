import CFastdive
import CoreGraphics

/// Draws the mascot: a soft pointer with a face. Everything is measured on a body that reaches
/// about 1 from its middle each way. Down is positive.
public enum Arrow {
    public static let ink = CGColor(srgbRed: 0.094, green: 0.094, blue: 0.098, alpha: 1)
    /// The end that points at things.
    public static let tip = CGPoint(x: -0.55, y: -0.94)

    public static let body: CGPath = {
        // The corners before they are rounded: the tip, the right wing, the notch and the tail.
        let corners: [(CGPoint, CGFloat)] = [
            (CGPoint(x: -0.67, y: -1.27), 0.22), (CGPoint(x: 1.34, y: 0.43), 0.19),
            (CGPoint(x: 0.19, y: 0.43), 0.38), (CGPoint(x: -0.54, y: 1.36), 0.21),
        ]
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -0.605, y: 0))
        for (i, corner) in corners.enumerated() {
            path.addArc(tangent1End: corner.0, tangent2End: corners[(i + 1) % corners.count].0, radius: corner.1)
        }
        path.closeSubpath()
        return path
    }()

    /// The eyes and the mouth, for the same body.
    public static func face(_ pose: FdPose) -> CGPath {
        let (x, y) = (Double(pose.look_x), Double(pose.look_y))
        let joy = min(max(Double(pose.joy), 0), 1)
        let open = max(Double(pose.eyes), 0)
        let path = CGMutablePath()
        /// A thick line with round ends. Core Graphics rounds well only on paths that are not tiny.
        func line(_ width: Double, _ place: CGAffineTransform, closed: Bool = false, _ points: [CGPoint]) {
            let line = CGMutablePath()
            line.addLines(between: points.map { CGPoint(x: $0.x * 1000, y: $0.y * 1000) })
            if closed { line.closeSubpath() }
            let thick = line.copy(strokingWithWidth: width * 1000, lineCap: .round, lineJoin: .round, miterLimit: 1)
            path.addPath(closed ? thick.union(line) : thick, transform: CGAffineTransform(scaleX: 0.001, y: 0.001).concatenating(place))
        }
        let along = (0...12).map { Double($0) / 6 - 1 }
        for side in [-1.0, 1.0] {
            // The eye on the far side is narrower, as on a head that turns.
            let width = (0.146 - 0.062 * joy) * (1 - side * (0.1 + 0.1 * x))
            // Upright, or bent like a smile. A shut eye is flat.
            let lid = CGAffineTransform(translationX: side * (0.205 - 0.012 * abs(x)), y: 0).scaledBy(x: 1, y: max(min(open * 2.2, 1), 0.3))
            line(width, lid, along.map { t in
                CGPoint(x: 0.095 * t * joy, y: 0.105 * t * open * (1 - joy) + (0.05 - 0.13 * (1 - t * t)) * joy)
            })
        }
        // The mouth bends with the mood, and opens to talk.
        let (smile, mouth) = (Double(pose.smile), min(max(Double(pose.mouth), 0), 1))
        let half = 0.105 + 0.035 * joy - 0.03 * mouth
        let place = CGAffineTransform(translationX: 0.02 * x, y: 0.325 + 0.02 * y)
        func lip(_ open: Double) -> [CGPoint] { along.map { t in CGPoint(x: half * t, y: 0.06 * smile * (1 - 0.8 * mouth) * (1 - t * t) + open * mouth * (1 - t * t).squareRoot()) } }
        if mouth > 0.02 {
            line(0.052, place, closed: true, lip(-0.03) + lip(0.13).reversed())
        } else {
            line(0.052, place, lip(0))
        }
        // The face leans with the body's long side, and slides to where it looks.
        let all = CGMutablePath()
        all.addPath(path, transform: CGAffineTransform(translationX: 0.045 + 0.075 * x, y: -0.17 + 0.07 * y).rotated(by: -0.21))
        return all
    }

    /// `size` is how far the body reaches from `center`.
    public static func draw(_ pose: FdPose, in c: CGContext, center: CGPoint, size: CGFloat, shadow: Bool = true) {
        let size = size * CGFloat(pose.size)
        let (r, g, b) = (CGFloat(pose.red), CGFloat(pose.green), CGFloat(pose.blue))
        func shade(_ by: CGFloat) -> CGColor {
            let to: CGFloat = by > 0 ? 1 : 0, part = abs(by)
            return CGColor(srgbRed: r + (to - r) * part, green: g + (to - g) * part, blue: b + (to - b) * part, alpha: 1)
        }
        c.saveGState()
        c.translateBy(x: center.x, y: center.y)
        c.rotate(by: CGFloat(pose.tilt))
        c.scaleBy(x: size, y: size)
        if shadow {
            c.saveGState()
            c.setShadow(offset: CGSize(width: 0, height: -size * 0.07), blur: size * 0.26, color: CGColor(gray: 0, alpha: 0.38))
            c.addPath(body)
            c.setFillColor(shade(0))
            c.fillPath()
            c.restoreGState()
        }
        c.saveGState()
        c.addPath(body)
        c.clip()
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [shade(0.13), shade(0), shade(-0.24)] as CFArray, locations: [0, 0.45, 1])!
        c.drawLinearGradient(gradient, start: CGPoint(x: 0.45, y: -0.6), end: CGPoint(x: -0.55, y: 0.95), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
        c.addPath(face(pose))
        c.setFillColor(CGColor(gray: 1, alpha: 1))
        c.fillPath()
        c.restoreGState()
    }
}
