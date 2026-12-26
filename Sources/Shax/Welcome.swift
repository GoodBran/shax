import SwiftUI
import UniformTypeIdentifiers

struct EngineNotice: View {
    var body: some View {
        VStack(spacing: 8) {
            Label("Install Mihomo or Clash Verge to add servers.", systemImage: "exclamationmark.triangle")
            Link("Installation Guide", destination: URL(string: "https://wiki.metacubex.one/en/startup/")!)
        }
        .frame(maxWidth: .infinity)
    }
}

struct MapIntro: View {
    @Environment(\.colorScheme) private var scheme
    var p: Paint { Paint(scheme) }
    var body: some View {
        let land = Atlas.shared.world
        ZStack {
            land.fill(p.dark ? Color(0x325C83) : Color(0xA9D8F8), style: FillStyle(eoFill: true))
            land.stroke(p.dark ? Color(0x4978A4) : Color(0xD9F0FF), lineWidth: 0.6)
            ForEach(
                [
                    CGPoint(x: 109, y: 109), CGPoint(x: 221, y: 215), CGPoint(x: 333, y: 88), CGPoint(x: 610, y: 115),
                    CGPoint(x: 639, y: 238),
                ], id: \.x
            ) { dot in
                Path { path in
                    path.move(to: dot)
                    path.addQuadCurve(
                        to: CGPoint(x: 347, y: 163),
                        control: CGPoint(
                            x: dot.x < 340 && dot.x > 300 ? 381 : dot.x * 0.58 + 146,
                            y: min(163, dot.y) - (dot.x > 300 && dot.x < 340 ? 30 : 79)))
                }.stroke(p.accent.opacity(0.65), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2.6, 5]))
                Circle().fill(p.accent).frame(width: 8, height: 8)
                    .overlay(Circle().stroke(p.paper, lineWidth: 1.6)).background(
                        Circle().fill(p.accent.opacity(0.16)).padding(-6)
                    ).position(dot)
            }
            AppMark(size: 101)
                .shadow(color: Color(0x214370, alpha: 0.2), radius: 12, y: 8).offset(y: 15)
        }.frame(width: 694, height: 295)
            .frame(maxWidth: .infinity).background(
                LinearGradient(
                    colors: p.dark ? [Color(0x173A5D), Color(0x192739)] : [Color(0xD8EFFD), Color(0xFCFDFF)],
                    startPoint: .top, endPoint: .bottom)
            ).clipped()
            .mask(
                LinearGradient(
                    stops: [.init(color: .black, location: 0.64), .init(color: .clear, location: 1)], startPoint: .top,
                    endPoint: .bottom)
            )
            .accessibilityHidden(true)
    }
}

struct AddPrompt: View {
    let model: AppModel
    @State private var chooseFile = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let p = Paint(scheme)
        let home = model.page == .connection
        VStack(spacing: 0) {
            if home {
                MapIntro()
            } else {
                Spacer()
                AppMark(size: 68).padding(.bottom, 22)
            }
            Text(home ? "Welcome to Span" : "Add a subscription")
                .font(.system(size: home ? 34 : 26, weight: .semibold)).tracking(-0.8)
            if model.hasEngine {
                Text("Add your subscription or a server link.\nChoose a location and connect when you’re ready.")
                    .font(.system(size: 16)).multilineTextAlignment(.center).foregroundStyle(p.muted).lineSpacing(4)
                    .padding(.top, 12)
                HStack(spacing: 11) {
                    Action(name: "Import File", symbol: "doc", wide: 136) { chooseFile = true }
                    Action(name: "Add Link", symbol: "link", kind: .primary, wide: 136) {
                        model.panel = .addSubscription
                    }
                }.disabled(model.locked || model.isDemo).padding(.top, home ? 38 : 22)
            } else {
                EngineNotice().padding(.top, 22)
            }
            Spacer()
            if home {
                Text("Span starts disconnected.").font(.system(size: 13)).foregroundStyle(p.muted).padding(.bottom, 32)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fileImporter(isPresented: $chooseFile, allowedContentTypes: [.data]) { result in
            if case .success(let url) = result { model.panel = .importProfile(url) }
        }
    }
}
