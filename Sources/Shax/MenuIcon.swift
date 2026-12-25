import AppKit

@MainActor
enum ShaxMenuIcon {
    private static let joined = makeImage(connected: true)
    private static let split = makeImage(connected: false)

    static func image(connected: Bool) -> NSImage {
        connected ? joined : split
    }

    private static func makeImage(connected: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.addPath(outline(connected: connected))
            context.fillPath()
            return true
        }
        image.isTemplate = true
        return image
    }

    // The two turns share the same outline, rotated around the center of an 18 pt canvas.
    // Join them in one contour to avoid an antialiased seam on the diagonal.
    private nonisolated static func outline(connected: Bool) -> CGPath {
        let path = CGMutablePath()
        for bottom in [false, true] {
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                bottom ? CGPoint(x: 18 - x, y: 18 - y) : CGPoint(x: x, y: y)
            }

            if !bottom || !connected { path.move(to: p(4.97, 9.5)) }
            path.addCurve(to: p(2.04, 5.58), control1: p(3.12, 8.55), control2: p(2.04, 7.12))
            path.addCurve(to: p(7.9, 1), control1: p(2.04, 2.91), control2: p(4.61, 1))
            path.addLine(to: p(15.25, 1))
            path.addCurve(to: p(16, 2.31), control1: p(16.24, 1), control2: p(16.61, 1.53))
            path.addLine(to: p(14.12, 4.51))
            path.addQuadCurve(to: p(12.85, 5), control: p(13.68, 5))
            path.addLine(to: p(6.95, 5))
            path.addQuadCurve(to: p(6.92, 5.39), control: p(6.15, 5))
            if connected {
                path.addLine(to: p(13.03, 8.5))
            } else {
                path.addLine(to: p(9.08, 6.51))
                path.addQuadCurve(to: p(9.23, 7.21), control: p(9.6, 6.77))
                path.addLine(to: p(6.93, 9.98))
                path.addQuadCurve(to: p(6.19, 10.11), control: p(6.63, 10.34))
                path.closeSubpath()
            }
        }
        if connected { path.closeSubpath() }
        return path
    }
}
