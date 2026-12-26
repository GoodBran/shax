import SwiftUI

/// What the connection looks like to a person. `AppModel.operation` still names the work in progress.
enum LinkState { case disconnected, connecting, connected, lost }

/// Two drops that become one. The menu bar icon and the status light share this outline.
enum MergeOutline {
    /// Drawn in an 18-point square. The drops touch halfway through, then the neck between them fills in.
    static let side: CGFloat = 18
    /// How close the drops come while they reach for each other.
    static let reach: ClosedRange<CGFloat> = 0.1...0.42

    /// - Parameters:
    ///   - progress: 0 for two separate drops, 1 for a single shape.
    ///   - hollow: Radius of the hole in the far drop. Use an even-odd fill.
    static func path(progress: CGFloat, hollow: CGFloat = 0) -> CGPath {
        // A spring can overshoot in either direction.
        let p = min(max(progress, 0), 1.08)
        let middle = side / 2
        let radius = 2.9 + 0.85 * p
        let offset = 5.1 - 0.85 * p
        let path = CGMutablePath()
        func circle(_ x: CGFloat, _ r: CGFloat) {
            path.addEllipse(in: CGRect(x: x - r, y: middle - r, width: 2 * r, height: 2 * r))
        }
        if p < 0.5 {
            circle(middle - offset, radius)
            circle(middle + offset, radius)
        } else {
            // Join the drops with two arcs that meet both circles at a tangent.
            let neck = 0.02 + 4.36 * (p - 0.5)
            let bend = (offset * offset + neck * neck - radius * radius) / (2 * (radius - neck))
            let height = bend + neck
            let angle = atan2(height, offset)
            func center(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: middle + x, y: middle + y) }
            path.addArc(
                center: center(-offset, 0), radius: radius, startAngle: angle, endAngle: -angle, clockwise: false)
            path.addArc(
                center: center(0, -height), radius: bend, startAngle: .pi - angle, endAngle: angle, clockwise: true)
            path.addArc(
                center: center(offset, 0), radius: radius, startAngle: .pi + angle, endAngle: .pi - angle,
                clockwise: false)
            path.addArc(
                center: center(0, height), radius: bend, startAngle: -angle, endAngle: .pi + angle, clockwise: true)
            path.closeSubpath()
        }
        if hollow > 0 { circle(middle + offset, hollow) }
        return path
    }
}

private struct MergeShape: Shape {
    var progress: CGFloat
    var hollow: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(progress, hollow) }
        set { (progress, hollow) = (newValue.first, newValue.second) }
    }
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / MergeOutline.side
        return Path(MergeOutline.path(progress: progress, hollow: max(0, hollow)))
            .applying(.init(scaleX: scale, y: scale))
    }
}

/// The status light. Shape carries the state, so it never depends on color alone.
struct MergeMark: View {
    let state: LinkState
    var size: CGFloat = 44
    @State private var progress: CGFloat = 0
    @State private var hollow: CGFloat = 0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let p = Paint(scheme)
        let color: Color =
            switch state {
            case .disconnected: p.dark ? Color(0x8E8E93) : Color(0x8492A3)
            case .connecting, .connected: p.accent
            case .lost: p.orange
            }
        MergeShape(progress: progress, hollow: hollow).fill(color, style: FillStyle(eoFill: true))
            .frame(width: size, height: size)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: state)
            .onAppear { settle(animated: false) }
            .onChange(of: state) { settle(animated: true) }
            .accessibilityHidden(true)
    }

    private func settle(animated: Bool) {
        let animated = animated && !reduceMotion
        let reach = MergeOutline.reach
        switch state {
        case .connecting:
            hollow = 0
            guard !reduceMotion else {
                progress = reach.upperBound
                return
            }
            progress = reach.lowerBound
            withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
                progress = reach.upperBound
            }
        case .connected, .disconnected, .lost:
            withAnimation(animated ? .spring(duration: 0.5, bounce: 0.28) : nil) {
                progress = state == .connected ? 1 : 0
                hollow = state == .lost ? 1.7 : 0
            }
        }
    }
}
