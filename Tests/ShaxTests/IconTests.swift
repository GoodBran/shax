import AppKit
import Testing

@testable import Shax

/// The menu bar has one color, so every state needs its own silhouette.
@Test(arguments: [1, 2]) @MainActor
func menuIconTellsEveryStateApartByShape(scale: Int) throws {
    let side = 18 * scale
    let bounds = NSRect(x: 0, y: 0, width: 18, height: 18)
    for state in [LinkState.disconnected, .connecting, .connected, .lost] {
        let icon = ShaxMenuIcon.image(for: state)
        #expect(icon.size == bounds.size)
        #expect(icon.isTemplate)

        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        context.cgContext.clear(bounds)
        icon.draw(in: bounds)
        NSGraphicsContext.restoreGraphicsState()

        func alpha(_ x: Int, _ y: Int) -> CGFloat {
            bitmap.colorAt(x: x, y: y)?.alphaComponent ?? -1
        }
        let center = side / 2
        // The near drop is always solid. Only a connection joins it to the far one.
        #expect(alpha(4 * scale, center) > 0.95)
        #expect(state == .connected ? alpha(center, center) > 0.95 : alpha(center, center) < 0.1)
        // The far drop goes hollow when the connection is lost.
        let far = alpha(14 * scale, center)
        #expect(state == .lost ? far < 0.2 : far > 0.95)
        #expect(
            (0..<side).allSatisfy { i in
                alpha(i, 0) == 0 && alpha(i, side - 1) == 0 && alpha(0, i) == 0 && alpha(side - 1, i) == 0
            })
    }
}

@Test func mergeOutlineStaysSmoothThroughTheWholeAnimation() {
    var width: CGFloat = 0
    for step in -5...115 {
        let box = MergeOutline.path(progress: CGFloat(step) / 100).boundingBoxOfPath
        // No flips, spikes or jumps while the drops move, including past either end.
        #expect(abs(box.midX - 9) < 0.01 && abs(box.midY - 9) < 0.01)
        #expect(box.width > 15.9 && box.width < 16.1 && box.height < 8)
        if width > 0 { #expect(abs(box.width - width) < 0.05) }
        width = box.width
    }
}
