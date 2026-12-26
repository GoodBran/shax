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
    static let steps = 20
    /// The frames the drops move between while connecting.
    static let reach = Int(MergeOutline.reach.lowerBound * CGFloat(steps))...Int(
        MergeOutline.reach.upperBound * CGFloat(steps))
    private static let frames = (0...steps).map { makeImage(progress: CGFloat($0) / CGFloat(steps)) }
    private static let lost = makeImage(progress: 0, hollow: 1.6)

    static func image(for state: LinkState) -> NSImage {
        switch state {
        case .disconnected: frames[0]
        case .connecting: frames[reach.upperBound]
        case .connected: frames[steps]
        case .lost: lost
        }
    }

    static func image(frame: Int) -> NSImage { frames[frame] }

    /// Draw both lines into the template to keep their width fixed and inherit menu bar contrast.
    static func image(_ mark: NSImage, rates: Rates?) -> NSImage {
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

    private static func makeImage(progress: CGFloat, hollow: CGFloat = 0) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.addPath(MergeOutline.path(progress: progress, hollow: hollow))
            context.fillPath(using: .evenOdd)
            return true
        }
        image.isTemplate = true
        return image
    }
}
