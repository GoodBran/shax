import SwiftUI

extension Color {
    init(_ value: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB, red: Double((value >> 16) & 255) / 255,
            green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255, opacity: alpha)
    }
    static let ink = Color(0x17191D)
    static let favorite = Color(0xF79403)
    static let azure = Color(0x0066EA)
}

struct Tap: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.974 : 1)
            .opacity(configuration.isPressed ? 0.76 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// Keeps its color in the menu bar panel, where the system switch turns gray whenever Span isn't active.
struct PillSwitch: ToggleStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        let p = Paint(scheme)
        Button {
            configuration.isOn.toggle()
        } label: {
            Capsule().fill(configuration.isOn ? Color(0x0067E9) : p.muted.opacity(0.42)).frame(width: 50, height: 30)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(.white).shadow(color: .black.opacity(0.18), radius: 1.5, y: 0.5).padding(3)
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: configuration.isOn)
        }.buttonStyle(Tap()).opacity(enabled ? 1 : 0.5)
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

struct SymbolButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 16
    var background: Color = .clear
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .medium))
                .contentTransition(.symbolEffect(.replace)).smoothly(Motion.page, symbol)
                .frame(width: 31, height: 31).background(background, in: Circle()).hoverFill(Circle())
        }.buttonStyle(Tap()).help(label).accessibilityLabel(label)
    }
}

/// In dark mode the surfaces are the neutral greys of macOS. Blue is only for the map, buttons and selections.
struct Paint {
    let dark: Bool
    init(_ scheme: ColorScheme) { dark = scheme == .dark }
    var background: Color { dark ? Color(0x1E1E1E) : Color(0xF8F9FB) }
    var strong: Color { dark ? Color(0xEBEBEB) : title }
    var muted: Color { dark ? Color(0xA6A6AA) : Color(0x526781) }
    var accent: Color { dark ? Color(0x3D9FFF) : Color(0x0064DE) }
    var paper: Color { dark ? Color(0x2A2A2A) : .white }
    var wash: Color { dark ? .white.opacity(0.095) : Color(0x143052, alpha: 0.08) }
    var line: Color { dark ? .white.opacity(0.1) : Color(0x182F4A, alpha: 0.115) }
    var title: Color { dark ? Color(0xF5F5F7) : Color(0x102D4F) }
    var subtitle: Color { dark ? Color(0xC3C5C9) : Color(0x435F7D) }
    var glass: Color { dark ? Color(0x252526, alpha: 0.86) : .white.opacity(0.91) }
    var red: Color { dark ? Color(0xFF6961) : Color(0xC72726) }
    var orange: Color { dark ? Color(0xFF9F40) : Color(0xC2570C) }
    var green: Color { dark ? Color(0x30D158) : Color(0x038766) }
}

struct MapArea: View {
    let code: String, w: CGFloat, h: CGFloat
    var large = false
    /// Fades one side so a title stays readable on top.
    var fog = true
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let (land, selection, grid) = Atlas.shared.paths(code, CGSize(width: w, height: h), large)
        let dark = scheme == .dark
        let mist = dark ? Color(0x171C22) : Color(0xECF6FF)
        let ocean =
            dark
            ? [Color(0x1F3448), Color(0x192A3B), Color(0x141F2B)] : [Color(0xC5E3F5), Color(0x8CD1F1), Color(0x89C0F2)]
        let coast = dark ? [Color(0x46494D), Color(0x34373A)] : [Color(0xF8FCFC), Color(0xE1F0EA)]
        let active =
            dark
            ? [Color(0x64C1FF), Color(0x1E97FF), Color(0x0A74F0)] : [Color(0x0D9BF8), Color(0x005ADF), Color(0x1242CD)]
        ZStack {
            LinearGradient(colors: ocean, startPoint: .topLeading, endPoint: .bottomTrailing)
            grid.stroke(dark ? .white.opacity(0.08) : Color(0x407EAE, alpha: 0.16), lineWidth: 0.65)
            land.fill(
                LinearGradient(colors: coast, startPoint: .top, endPoint: .bottom), style: FillStyle(eoFill: true))
            land.stroke(dark ? .white.opacity(0.16) : Color(0x67A3BA, alpha: 0.44), lineWidth: 0.6)
            selection.fill(
                LinearGradient(colors: active, startPoint: .top, endPoint: .bottom), style: FillStyle(eoFill: true)
            )
            .shadow(color: Color(dark ? 0x108AFD : 0x164EAC, alpha: 0.38), radius: large ? 6 : 2, y: large ? 4 : 2)
            selection.stroke(.white.opacity(0.85), lineWidth: large ? 0.95 : 0.55)
            if selection.isEmpty {
                Image(systemName: "globe").font(.system(size: h * 0.55, weight: .thin)).foregroundStyle(
                    .white.opacity(0.8)
                )
                .offset(x: large ? w * 0.235 : 0)
            }
            if large && fog {
                LinearGradient(
                    stops: [
                        .init(color: mist, location: 0), .init(color: mist.opacity(0.96), location: 0.228),
                        .init(color: mist.opacity(0.64), location: 0.405),
                        .init(color: mist.opacity(0), location: 0.655),
                    ],
                    startPoint: .leading, endPoint: .trailing)
            }
        }.frame(width: w, height: h).clipped()
            // Draw the coastlines on the GPU. On the main thread they hold up every page change.
            .drawingGroup(opaque: true)
            .accessibilityHidden(true)
    }
}

/// Span's own artwork, so flags look the same on every Mac. A few regions have none and show their letters.
struct Flag: View {
    let code: String
    var size: CGFloat = 18
    @MainActor private static var images = [String: NSImage?]()
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Paint(scheme)
        let height = (size * 0.8).rounded()
        let shape = RoundedRectangle(cornerRadius: size * 0.16, style: .continuous)
        Group {
            if let image = Self.image(code) {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                p.wash.overlay {
                    if code == Regions.unknown {
                        Image(systemName: "globe").font(.system(size: size * 0.6, weight: .medium))
                    } else {
                        Text(code).font(.system(size: size * 0.52, weight: .bold))
                    }
                }.foregroundStyle(p.muted)
            }
        }
        .frame(width: (height * 4 / 3).rounded(), height: height).clipShape(shape)
        // Keeps white flags from fading into the background.
        .overlay(shape.strokeBorder(p.dark ? .white.opacity(0.16) : .black.opacity(0.14), lineWidth: 0.5))
        .accessibilityHidden(true)
    }

    static func image(_ code: String) -> NSImage? {
        if let known = images[code] { return known }
        let image = Bundle.shaxArtwork.url(forResource: code, withExtension: "svg", subdirectory: "Flags")
            .flatMap(NSImage.init(contentsOf:))
        images[code] = image
        return image
    }
}

struct Line: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View { Rectangle().fill(Paint(scheme).line).frame(height: 0.75) }
}

struct Paper: ViewModifier {
    var radius: CGFloat
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let r = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let p = Paint(scheme)
        content.background(p.paper, in: r).overlay(r.strokeBorder(p.line, lineWidth: 0.7))
    }
}
extension View {
    func paper(_ radius: CGFloat = 16) -> some View { modifier(Paper(radius: radius)) }
}
struct Action: View {
    enum Kind { case primary, secondary, strong, danger, text }
    let name: String
    var symbol: String? = nil
    var kind: Kind = .secondary
    var wide: CGFloat? = nil
    var height: CGFloat = 36
    var enabled = true
    var perform: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Paint(scheme)
        let bg: Color =
            switch kind {
            case .primary: Color(0x0067E9)
            case .secondary: p.wash
            case .strong: p.dark ? .white : Color(0x22272D)
            case .danger: Color(0xCE3534)
            case .text: .clear
            }
        let fg: Color =
            switch kind {
            case .primary, .danger: .white
            case .secondary: p.strong
            case .strong: p.dark ? Color.ink : .white
            case .text: p.accent
            }
        let tint: Color? =
            switch kind {
            case .primary, .danger: .white.opacity(0.13)
            case .secondary: nil
            case .strong: p.dark ? .black.opacity(0.1) : .white.opacity(0.13)
            case .text: .clear
            }
        Button(action: perform) {
            HStack(spacing: 7) {
                if let symbol { Image(systemName: symbol).font(.system(size: 14, weight: .semibold)) }
                Text(name).font(.system(size: 14, weight: kind == .secondary || kind == .text ? .medium : .semibold))
                    .fixedSize()
            }
            .padding(.horizontal, wide == nil && kind != .text ? 17 : 0)
            .frame(width: wide, height: height).foregroundStyle(fg).background(bg, in: Capsule())
            .hoverFill(Capsule(), tint)
        }.buttonStyle(Tap()).disabled(!enabled).opacity(enabled ? 1 : 0.4)
            .smoothly(Motion.page, enabled)
    }
}

struct Choice: View {
    let selected: Bool
    var square = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Paint(scheme)
        Image(
            systemName: square
                ? (selected ? "checkmark.square.fill" : "square") : selected ? "checkmark.circle.fill" : "circle"
        )
        .font(.system(size: 19)).symbolRenderingMode(.palette)
        .foregroundStyle(selected ? Color.white : p.muted.opacity(0.55), p.accent)
        .contentTransition(.opacity).smoothly(Motion.page, selected)
    }
}
struct Tabs: View {
    let names: [String], selected: Int
    var width: CGFloat? = nil
    var onPick: (Int) -> Void
    @Environment(\.colorScheme) private var scheme

    private struct Places: PreferenceKey {
        static let defaultValue = [Int: Anchor<CGRect>]()
        static func reduce(value: inout [Int: Anchor<CGRect>], nextValue: () -> [Int: Anchor<CGRect>]) {
            value.merge(nextValue()) { $1 }
        }
    }

    var body: some View {
        let p = Paint(scheme)
        HStack(spacing: 3) {
            ForEach(names.indices, id: \.self) { i in
                Button {
                    onPick(i)
                } label: {
                    Text(names[i]).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        .padding(.horizontal, width == nil ? 14 : 0).frame(width: width, height: 28)
                        .foregroundStyle(selected == i ? p.strong : p.muted)
                        .anchorPreference(key: Places.self, value: .bounds) { [i: $0] }
                }.buttonStyle(Tap()).accessibilityAddTraits(selected == i ? .isSelected : [])
            }
        }
        // One capsule behind every label, so it never covers the ones it passes.
        .backgroundPreferenceValue(Places.self) { places in
            GeometryReader { area in
                if let place = places[selected].map({ area[$0] }) {
                    Capsule().fill(p.dark ? Color(0x5C5C5E) : p.paper)
                        .shadow(color: .black.opacity(0.15), radius: 1.5, y: 0.8)
                        .frame(width: place.width, height: place.height).offset(x: place.minX, y: place.minY)
                }
            }
        }
        .padding(3).background(p.wash, in: Capsule())
            .smoothly(Motion.slide, selected)
    }
}

struct Field: View {
    let hint: String
    @Binding var value: String
    var icon: String? = nil
    @Environment(\.isResting) private var resting
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Paint(scheme)
        HStack(spacing: 8) {
            if let icon { Image(systemName: icon).foregroundStyle(p.muted) }
            TextField(hint, text: $value).textFieldStyle(.plain).accessibilityLabel(hint).disabled(resting).focused($focused)
            // Only where someone is typing, so a form with several fields stays quiet.
            if focused, !value.isEmpty {
                Button {
                    value = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(p.muted.opacity(0.78))
                }
                .buttonStyle(.plain).accessibilityLabel("Clear")
            }
        }.font(.system(size: 14)).padding(.horizontal, 12).frame(height: 36).paper(11)
    }
}
struct Detail: View {
    let name: String, value: String
    var symbol: String? = nil
    var height: CGFloat = 43
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Paint(scheme)
        HStack(spacing: 11) {
            if let symbol { Image(systemName: symbol).frame(width: 20).foregroundStyle(p.muted) }
            Text(name)
            Spacer()
            Text(value).foregroundStyle(p.muted).lineLimit(1)
        }.frame(height: height)
    }
}
struct Headline: View {
    let title: String
    var sub: String? = nil
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 26, weight: .semibold)).tracking(-0.55)
            if let sub {
                Text(sub).foregroundStyle(Paint(scheme).muted).lineSpacing(2).fixedSize(
                    horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
struct Badge: View {
    let symbol: String
    var color: Color = Color(0x087BFA)
    var size: CGFloat = 38
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.47, weight: .medium))
            .foregroundStyle(color).frame(width: size, height: size)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: size * 0.285, style: .continuous))
    }
}
struct NextArrow: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(.gray.opacity(0.8))
    }
}

struct Devices: View {
    let code: String
    func screen(_ w: CGFloat, _ h: CGFloat, _ radius: CGFloat, _ bezel: CGFloat) -> some View {
        MapArea(code: code, w: w - 2 * bezel, h: h - 2 * bezel)
            .clipShape(RoundedRectangle(cornerRadius: radius - bezel, style: .continuous))
            .frame(width: w, height: h).background(Color(0x12141A))
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color(0xCBCDD3), Color(0x5F6470)], startPoint: .topLeading,
                            endPoint: .bottomTrailing), lineWidth: 0.8)
            )
            .shadow(color: .black.opacity(0.19), radius: 3, y: 2)
    }
    var body: some View {
        ZStack(alignment: .bottom) {
            Ellipse().fill(.black.opacity(0.17)).frame(width: 170, height: 5).blur(radius: 3)
            VStack(spacing: 0) {
                screen(121, 76, 5.3, 3.2)
                    .overlay(alignment: .top) {
                        RoundedRectangle(cornerRadius: 1.5).fill(.black).frame(width: 13, height: 3.5).offset(y: 1)
                    }
                RoundedRectangle(cornerRadius: 2.2)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(0x737782), Color(0xDFE4ED), Color(0xB2B8C1), Color(0xDDE0E6), Color(0x686D7B),
                            ], startPoint: .leading, endPoint: .trailing)
                    )
                    .frame(width: 141, height: 4.2).overlay(alignment: .top) {
                        Capsule().fill(Color.black.opacity(0.18)).frame(width: 19, height: 1.7)
                    }
            }.padding(.bottom, 4)
            screen(47, 63, 5.3, 3.3).offset(x: 67)
            screen(25, 51, 5.2, 1.85)
                .overlay(alignment: .top) { Capsule().fill(.black).frame(width: 7, height: 2.5).offset(y: 2.5) }
                .offset(x: -60)
        }.frame(width: 190, height: 88)
    }
}

private struct SheetStyle: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.font(.system(size: 14)).padding(26).frame(width: 566)
            .background(Paint(scheme).background)
    }
}
extension View {
    func spanSheet() -> some View { modifier(SheetStyle()) }
}
