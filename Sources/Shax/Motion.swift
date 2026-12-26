import SwiftUI

/// Span's few speeds. Things under the pointer answer at once, and anything that moves settles without a bounce.
enum Motion {
    static let hover = Animation.easeOut(duration: 0.12)
    static let page = Animation.easeInOut(duration: 0.2)
    static let settle = Animation.smooth(duration: 0.28)
    /// A tab and its page share this, so they travel as one.
    static let slide = Animation.smooth(duration: 0.34)
    static let map = Animation.easeInOut(duration: 0.45)
}

extension AnyTransition {
    /// One thing leaves before the next arrives, so two lines of text never blur together.
    static var swap: AnyTransition { swap(x: 0) }
    static func swap(x: CGFloat) -> AnyTransition {
        .asymmetric(
            insertion: .offset(x: x).combined(with: .opacity).animation(.smooth(duration: 0.26).delay(0.05)),
            removal: .offset(x: x / 2).combined(with: .opacity).animation(.easeOut(duration: 0.1)))
    }
    /// The new page appears over the old one, which waits underneath until it's covered.
    static var cover: AnyTransition {
        .asymmetric(insertion: .opacity, removal: .opacity.animation(.linear(duration: 0.01).delay(0.2)))
    }
}

/// Pages that slide past in the direction of the chosen tab.
///
/// They stand on one track and only the track moves, so two pages can never drift apart or overlap.
/// Every page stays built, so nothing is created while they move, and each keeps its scroll
/// position and typed text.
struct Pager<ID: Hashable, Page: View>: View {
    let pages: [ID]
    let current: ID
    let content: (ID) -> Page
    @State private var track: PagerTrack<ID>
    @State private var shift = 0
    /// The others are built just after the first page has settled in.
    @State private var ready = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isResting) private var resting

    init(pages: [ID], current: ID, @ViewBuilder content: @escaping (ID) -> Page) {
        self.pages = pages
        self.current = current
        self.content = content
        _track = State(initialValue: PagerTrack(front: current))
    }

    var body: some View {
        GeometryReader { geo in
            // Pages are at most this wide, so a larger window doesn't make them travel further.
            let step = reduceMotion ? 0 : min(geo.size.width, 800)
            ZStack {
                ForEach(pages, id: \.self) { id in
                    let front = id == track.front
                    let visible = front || track.leaving.contains(id)
                    if ready || visible {
                        content(id)
                            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                            .environment(\.isResting, resting || !visible)
                            .opacity(front || (visible && !reduceMotion) ? 1 : 0)
                            .smoothlyFading(reduceMotion, front)
                            .offset(x: CGFloat(track.places[id] ?? 0) * step)
                            .allowsHitTesting(front).accessibilityHidden(!front)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .offset(x: -CGFloat(shift) * step)
        }
        .clipped()
        .onChange(of: current) {
            track.move(to: current, in: pages)
            withAnimation(reduceMotion ? nil : Motion.slide) { shift = track.places[current] ?? 0 }
        }
        .task(id: current) {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            track.leaving = []
            ready = true
        }
    }
}

/// Where each page stands. The next one takes the place beside the page in front, so going between
/// the ends skips the page in the middle.
struct PagerTrack<ID: Hashable> {
    private(set) var front: ID
    private(set) var places: [ID: Int]
    /// Pages still on their way out.
    var leaving = Set<ID>()

    init(front: ID) {
        self.front = front
        places = [front: 0]
    }

    mutating func move(to next: ID, in pages: [ID]) {
        guard next != front, let from = pages.firstIndex(of: front), let to = pages.firstIndex(of: next) else { return }
        let place = places[front, default: 0] + (to > from ? 1 : -1)
        // After quick changes, an older page may still be standing there.
        leaving = leaving.filter { $0 != next && places[$0] != place }
        leaving.insert(front)
        places[next] = place
        front = next
    }
}

extension View {
    /// Crossfade in place of movement, for people who asked for less of it.
    fileprivate func smoothlyFading(_ on: Bool, _ value: Bool) -> some View {
        animation(on ? Motion.page : nil, value: value)
    }
}

extension EnvironmentValues {
    /// True for a page that is out of sight, so its fields don't take the keyboard.
    @Entry var isResting = false
}

private struct Smoothly<Value: Equatable>: ViewModifier {
    let animation: Animation?
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View { content.animation(reduceMotion ? nil : animation, value: value) }
}

private struct HoverFill<S: Shape>: ViewModifier {
    let shape: S
    let color: Color?
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content
            .overlay {
                shape.fill(color ?? Paint(scheme).wash).opacity(hovering && enabled ? 1 : 0).allowsHitTesting(false)
            }
            .onHover { hovering = $0 }
            .animation(Motion.hover, value: hovering)
    }
}

extension View {
    /// Animate a change, unless the person asked for less motion.
    func smoothly<Value: Equatable>(_ animation: Animation? = Motion.settle, _ value: Value) -> some View {
        modifier(Smoothly(animation: animation, value: value))
    }
    /// Answer the pointer with a light tint.
    func hoverFill(_ shape: some Shape, _ color: Color? = nil) -> some View {
        modifier(HoverFill(shape: shape, color: color))
    }
}
