import AppKit
import SwiftUI

/// The menu bar panel's card. The website images use the same view.
struct QuickCard: View {
    nonisolated static let width: CGFloat = 338
    let model: AppModel
    let options: MenuBarOptions
    let toggle: () -> Void
    let open: (Page?) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Paint(scheme)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        QuickControls(model: model, options: options, toggle: toggle, open: open)
            .font(.system(size: 14)).foregroundStyle(p.strong)
            .clipShape(shape).background(p.background, in: shape)
            .overlay(shape.strokeBorder(p.dark ? .white.opacity(0.14) : .black.opacity(0.07), lineWidth: 0.5))
    }
}

/// A panel of our own instead of a popover. A popover grows out of a point and bounces for a third of a second,
/// and builds its contents while you wait. This one is ready before the click, and only fades and settles.
@MainActor
final class QuickPanel {
    /// Joins every desktop. Otherwise macOS opens it on a hidden one when a full-screen app fills the display.
    static let behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    /// Clear space around the card for its shadow, and below it so the card can grow without resizing the window.
    private static let margin: CGFloat = 34
    private static let height: CGFloat = 720

    @MainActor @Observable
    fileprivate final class Stage {
        var shown = false
        /// Changes made while the panel is closed shouldn't play back when it opens.
        var live = false
        /// Start fresh after each visit, without a leftover hover or scroll position.
        var visit = 0
        @ObservationIgnored var card = CGRect.zero
    }

    private final class Window: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    private struct Root: View {
        let stage: Stage
        let card: () -> QuickCard
        @Environment(\.colorScheme) private var scheme
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let dark = scheme == .dark
            card().id(stage.visit)
                .transaction { [live = stage.live] in
                    guard !live else { return }
                    $0.animation = nil
                    $0.disablesAnimations = true
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { stage.card = $0 }
                // Shade a plain shape, not the contents, so the panel stays cheap to move.
                .background {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Paint(scheme).background)
                        .shadow(color: .black.opacity(dark ? 0.24 : 0.08), radius: 2, y: 1)
                        .shadow(color: .black.opacity(dark ? 0.42 : 0.2), radius: 15, y: 8)
                }
                .scaleEffect(stage.shown || reduceMotion ? 1 : 0.965, anchor: .top)
                .opacity(stage.shown ? 1 : 0)
                .padding(QuickPanel.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private let stage = Stage()
    private let window: Window
    private let card: () -> QuickCard
    private var monitors = [Any]()
    private var closedAt = -TimeInterval.infinity
    private(set) var isOpen = false
    var didClose: () -> Void = {}

    init(card: @escaping () -> QuickCard) {
        self.card = card
        let size = NSSize(width: QuickCard.width + 2 * Self.margin, height: Self.height)
        window = Window(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .statusBar
        window.collectionBehavior = Self.behavior
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.setAccessibilityTitle("Quick Controls")
        let host = NSHostingView(rootView: Root(stage: stage, card: card))
        host.sizingOptions = []
        window.contentView = host
        prepare()
    }

    /// Where the card goes: centered under the icon, and inside the screen.
    nonisolated static func place(under icon: NSRect, in screen: NSRect) -> NSPoint {
        let edge: CGFloat = 8
        let x = min(max(icon.midX - QuickCard.width / 2, screen.minX + edge), screen.maxX - edge - QuickCard.width)
        return NSPoint(x: x, y: min(icon.minY, screen.maxY) - 5)
    }

    /// - Parameter time: When the click happened, to ignore the click that has just closed the panel.
    func open(under icon: NSRect, in screen: NSRect, at time: TimeInterval) {
        guard !isOpen, abs(time - closedAt) > 0.05 else { return }
        isOpen = true
        stage.live = true
        // Its mark only starts moving when it appears.
        if card().model.linkState == .connecting { stage.visit += 1 }
        let top = Self.place(under: icon, in: screen)
        window.setFrameOrigin(NSPoint(x: top.x - Self.margin, y: top.y + Self.margin - Self.height))
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        watch()
        // Draw the first frame before moving, so its cost never shows up as a stutter.
        window.displayIfNeeded()
        DispatchQueue.main.async { [self] in
            guard isOpen else { return }
            withAnimation(.smooth(duration: 0.2)) { stage.shown = true }
        }
    }

    func close(animated: Bool = true) {
        guard isOpen else { return }
        isOpen = false
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        didClose()
        withAnimation(animated ? .easeOut(duration: 0.13) : nil) {
            stage.shown = false
        } completion: { [weak self] in
            self?.finish()
        }
        if !animated { finish() }
    }

    private func finish() {
        guard !isOpen, window.isVisible else { return }
        window.orderOut(nil)
        stage.live = false
        stage.visit += 1
        prepare()
    }

    /// Build and lay out the card ahead of the next click.
    private func prepare() {
        DispatchQueue.main.async { [self] in
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }

    /// Only while the panel is open, notice clicks elsewhere and the Escape key.
    private func watch() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let outside = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            let time = event.timestamp
            MainActor.assumeIsolated {
                self?.closedAt = time
                self?.close()
            }
        }) {
            monitors.append(outside)
        }
        if let inside = NSEvent.addLocalMonitorForEvents(matching: clicks.union(.keyDown), handler: { [weak self] event in
            MainActor.assumeIsolated { self?.passes(event) ?? true } ? event : nil
        }) {
            monitors.append(inside)
        }
    }

    private func passes(_ event: NSEvent) -> Bool {
        // An open explanation handles its own clicks and keys first.
        let nested = window.childWindows?.contains { $0.isVisible } == true
        if event.type == .keyDown {
            guard event.keyCode == 53, !nested, event.window === window else { return true }
            close()
            return false
        }
        if event.window === window {
            let point = event.locationInWindow
            let height = window.frame.height
            guard !nested, !stage.card.contains(CGPoint(x: point.x, y: height - point.y)) else { return true }
            close()
        } else if event.window.map({ window.childWindows?.contains($0) == true }) != true {
            // The icon's own click arrives here too, just before its action.
            closedAt = event.timestamp
            close()
        }
        return true
    }
}
