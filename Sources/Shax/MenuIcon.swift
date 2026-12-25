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

    // The two rounded ribbon tips meet on the diagonal. Use one contour for the solid state.
    private nonisolated static func outline(progress: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for bottom in [false, true] {
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                bottom ? CGPoint(x: 18 - x, y: 18 - y) : CGPoint(x: x, y: y)
            }
            func tip(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                p(x + 2.45 * progress, y + 1.15 * progress)
            }
            if !bottom || progress < 1 { path.move(to: p(5.4, 9.12)) }
            path.addCurve(to: p(2.3, 5.38), control1: p(3.33, 8.16), control2: p(2.3, 7.13))
            path.addCurve(to: p(7.6, 1.5), control1: p(2.3, 2.92), control2: p(4.45, 1.5))
            path.addLine(to: p(15.03, 1.5))
            path.addCurve(to: p(15.66, 2.79), control1: p(15.86, 1.5), control2: p(16.14, 2.15))
            path.addLine(to: p(14.55, 4.03))
            path.addQuadCurve(to: p(13.45, 4.5), control: p(14.12, 4.5))
            path.addLine(to: p(7.12, 4.5))
            path.addCurve(to: p(6.8, 6.14), control1: p(5.8, 4.5), control2: p(5.55, 5.56))
            if progress == 1 {
                path.addLine(to: p(12.6, 8.88))
            } else {
                path.addLine(to: tip(8.03, 6.72))
                path.addQuadCurve(to: tip(8.24, 7.41), control: tip(8.6, 6.96))
                path.addLine(to: tip(6.68, 9.13))
                path.addQuadCurve(to: tip(5.94, 9.37), control: tip(6.38, 9.51))
                path.closeSubpath()
            }
        }
        if progress == 1 { path.closeSubpath() }
        return path
    }
}
