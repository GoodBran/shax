import AppKit

extension Rates {
    /// Bound the label width when a connection jumps between orders of magnitude.
    static func speed(_ value: Double) -> String {
        guard value.isFinite, value >= 1 else { return "0 B/s" }
        var rate = value
        let units = ["B", "KB", "MB", "GB", "TB"]
        var index = 0
        while rate >= 999.5, index < units.count - 1 {
            index += 1
            rate /= 1000
        }
        let number = String(format: rate < 9.95 && index > 0 ? "%.1f" : "%.0f", min(rate, 999))
        return "\(number) \(units[index])/s"
    }
}

@MainActor
enum ShaxMenuIcon {
    static let steps = 10
    private static let frames = (0...steps).map { makeImage(progress: CGFloat($0) / CGFloat(steps)) }

    static func image(connected: Bool) -> NSImage {
        frames[connected ? steps : 0]
    }

    /// Draw both lines into the template to keep their width fixed and inherit menu bar contrast.
    static func image(frame: Int, rates: Rates?) -> NSImage {
        let mark = frames[frame]
        guard let rates else { return mark }
        let bitmap = NSImage(size: .init(width: 78, height: 21))
        bitmap.lockFocus()
        mark.draw(in: NSRect(x: 0, y: 1.5, width: 18, height: 18))
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        for (symbol, rate, y) in [("↓", rates.down, 10), ("↑", rates.up, 0)] {
            let text = "\(symbol) \(Rates.speed(rate))" as NSString
            text.draw(at: NSPoint(x: 22, y: y), withAttributes: attributes)
        }
        bitmap.unlockFocus()
        bitmap.isTemplate = true
        return bitmap
    }

    private static func makeImage(progress: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.addPath(outline(progress: progress))
            context.fillPath()
            return true
        }
        image.isTemplate = true
        return image
    }

    // The two halves of the bridge meet as the sun appears.
    private nonisolated static func outline(progress: CGFloat) -> CGPath {
        let path = CGMutablePath()
        var transform = CGAffineTransform(a: 0.086, b: 0, c: 0, d: 0.086, tx: 0.4, ty: 0.4)
        let lift = 1 - progress
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y * 1.13 - 0.57) }
        if progress == 1 {
            path.move(to: pt(8, 132))
            path.addLine(to: pt(8, 104))
            path.addCurve(to: pt(100, 43), control1: pt(33, 95), control2: pt(47, 43))
            path.addCurve(to: pt(192, 104), control1: pt(153, 43), control2: pt(167, 95))
            path.addLine(to: pt(192, 132))
            path.addQuadCurve(to: pt(190, 134), control: pt(192, 134))
            path.addLine(to: pt(161, 134))
            path.addQuadCurve(to: pt(155, 128), control: pt(156, 134))
            path.addCurve(to: pt(100, 73), control1: pt(151, 98), control2: pt(130, 73))
            path.addCurve(to: pt(45, 128), control1: pt(70, 73), control2: pt(49, 98))
            path.addQuadCurve(to: pt(39, 134), control: pt(44, 134))
            path.addLine(to: pt(10, 134))
            path.addQuadCurve(to: pt(8, 132), control: pt(8, 134))
            path.closeSubpath()
        } else {
            for right in [false, true] {
                func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                    CGPoint(x: right ? 200 - x : x, y: y * 1.13 - 0.57)
                }
                path.move(to: pt(8, 132))
                path.addLine(to: pt(8, 104))
                path.addCurve(
                    to: pt(100 - 23 * lift, 43 + 3.6 * lift), control1: pt(33, 95), control2: pt(47, 43 + 13 * lift))
                path.addLine(to: pt(100 - 23 * lift, 73 + 5.8 * lift))
                path.addCurve(to: pt(45, 128), control1: pt(70 - lift * 13, 73 + 17 * lift), control2: pt(49, 98))
                path.addQuadCurve(to: pt(39, 134), control: pt(44, 134))
                path.addLine(to: pt(10, 134))
                path.addQuadCurve(to: pt(8, 132), control: pt(8, 134))
                path.closeSubpath()
            }
        }
        let radius = 22.5 * progress
        if radius > 0 {
            path.addEllipse(in: CGRect(x: 100 - radius, y: 127.12 - radius, width: 2 * radius, height: 2 * radius))
        }
        return path.copy(using: &transform) ?? CGMutablePath()
    }
}
