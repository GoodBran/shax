import AppKit
import Testing

@testable import Shax

@Test(arguments: [1, 2]) @MainActor
func menuIconHasAVisibleBreakOnlyWhenDisconnected(scale: Int) throws {
    let side = 18 * scale
    let bounds = NSRect(x: 0, y: 0, width: 18, height: 18)
    for connected in [false, true] {
        let icon = ShaxMenuIcon.image(connected: connected)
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
        // The arch feet remain visible while the center and sun appear together.
        #expect(alpha(2 * scale, 10 * scale) > 0.85)
        #expect(alpha(side - 2 * scale - 1, 10 * scale) > 0.85)
        for y in [5, 11] {
            let center = alpha(side / 2, y * scale)
            #expect(connected ? center > 0.95 : center < 0.1)
        }
        #expect(
            (0..<side).allSatisfy { i in
                alpha(i, 0) == 0 && alpha(i, side - 1) == 0 && alpha(0, i) == 0 && alpha(side - 1, i) == 0
            })
    }
}
