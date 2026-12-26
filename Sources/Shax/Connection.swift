import SwiftUI

extension AppModel {
    var regionCode: String { selected.map(prefs.region) ?? Regions.unknown }
    /// Shown under the location's name, so a city with the same name isn't repeated.
    var serverLine: String {
        let city = selected?.city == Regions.name(regionCode) ? nil : selected?.city
        return [city, selectedFeed?.name].compactMap { $0 }.joined(separator: "  ·  ")
    }
    /// The second line beside the status light.
    var linkNote: String {
        switch linkState {
        case .disconnected:
            hasEngine ? (busy ? selected?.city ?? "—" : wholeMac ? "Ready to connect this Mac" : "Ready for the apps you set up") : "Span can’t find its engine"
        case .connecting:
            waitingForNetwork ? "Span reconnects as soon as there is one" : "Reaching \(selected?.city ?? "—")"
        case .connected:
            "\(selected?.delayText ?? "—")  ·  ↓ \(Rates.speed(rates.last?.down ?? 0))  ·  ↑ \(Rates.speed(rates.last?.up ?? 0))"
        case .lost: Self.lossNote
        }
    }
    /// Only starting a connection asks for attention. Ending one stays quiet.
    var toggleKind: Action.Kind { connecting || recovering || (connected && loss == nil) ? .secondary : .primary }
    func browse(_ code: String? = nil) {
        page = .servers
        browsingCode = code
    }
}

struct ConnectionView: View {
    let model: AppModel
    @State private var confirmDisconnect = false
    @Environment(\.colorScheme) private var scheme
    private var p: Paint { Paint(scheme) }

    var body: some View {
        Group {
            if model.empty {
                AddPrompt(model: model).transition(.opacity)
            } else {
                GeometryReader { geo in
                    let width = geo.size.width
                    let height = max(272, geo.size.height - 202)
                    VStack(spacing: 0) {
                        hero(width, height)
                        controls
                        Line().padding(.horizontal, 27)
                        others.padding(.horizontal, 27).padding(.top, 12)
                        Spacer(minLength: 0)
                    }
                }.transition(.opacity)
            }
        }
        .smoothly(Motion.settle, model.empty)
        // The map is a button, so the part under the title bar needs a handle of its own.
        .overlay(alignment: .top) { TitleStrip() }
        .overlay(alignment: .topTrailing) {
            SymbolButton(symbol: "gearshape", label: "Settings", background: p.glass) {
                model.page = .settings
            }.padding(.trailing, 19).padding(.top, 12)
        }
        .confirmStopSharing(model, disconnecting: true, when: $confirmDisconnect)
    }

    private func hero(_ w: CGFloat, _ h: CGFloat) -> some View {
        let code = model.regionCode
        return Button {
            model.browse()
        } label: {
            ZStack { MapArea(code: code, w: w, h: h, large: true).id(code).transition(.opacity) }
                .smoothly(Motion.map, code)
                .connectionTint(model.linkState)
                .overlay(alignment: .leading) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 12) {
                            Text(Regions.name(code)).font(.system(size: 49, weight: .semibold)).tracking(-1.05)
                                .lineLimit(1).minimumScaleFactor(0.56)
                            Image(systemName: "chevron.down").font(.system(size: 13, weight: .bold))
                                .frame(width: 27, height: 27).background(p.glass, in: Circle())
                                .hoverFill(Circle())
                        }
                        Text(model.serverLine).font(.system(size: 16, weight: .medium)).foregroundStyle(p.subtitle)
                            .lineLimit(1).truncationMode(.middle).padding(.leading, 2)
                    }.frame(maxWidth: w * 0.48, alignment: .leading).foregroundStyle(p.title).padding(.leading, 32)
                        .offset(y: -9).contentTransition(.opacity).smoothly(Motion.map, code)
                }
        }.buttonStyle(.plain)
            .overlay { WindowHandle { model.browse() }.accessibilityHidden(true) }
            .help("Choose a location or server")
            .overlay(alignment: .bottomLeading) {
                if model.sharing {
                    Button {
                        model.page = .gateway
                    } label: {
                        Label(model.gatewayStatus, systemImage: "personalhotspot").font(
                            .system(size: 13, weight: .medium)
                        )
                        .padding(.horizontal, 12).frame(height: 30).foregroundStyle(p.title).background(
                            p.glass, in: Capsule()).hoverFill(Capsule())
                    }.buttonStyle(Tap()).padding(.leading, 33).padding(.bottom, 32)
                }
            }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button {
                model.panel = .details
            } label: {
                HStack(spacing: 13) {
                    MergeMark(state: model.linkState, size: 49)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.menuStatus).font(.system(size: 18, weight: .semibold))
                        Text(model.linkNote).font(.system(size: 13.5)).monospacedDigit().foregroundStyle(p.muted)
                            .minimumScaleFactor(0.85)
                    }.lineLimit(1).contentTransition(.opacity).smoothly(Motion.hover, model.linkState)
                }.frame(height: 46)
            }.buttonStyle(Tap()).help("Connection details and traffic")
            if let loss = model.loss { LossControls(model: model, loss: loss) }
            Spacer(minLength: 0)
            Action(
                name: model.sharing ? "Gateway" : "Share", symbol: "laptopcomputer.and.iphone",
                wide: model.sharing ? 122 : 104, height: 40
            ) {
                model.page = .gateway
            }
            Action(
                name: model.toggleTitle, kind: model.toggleKind, wide: 124, height: 40,
                enabled: model.canToggleConnection
            ) {
                if model.sharing { confirmDisconnect = true } else { model.toggleConnection() }
            }
        }.padding(.horizontal, 27).frame(height: 91).smoothly(Motion.page, model.linkState)
    }

    /// Everywhere except here: the map already shows the current location.
    private var others: some View {
        let others = model.otherServers
        let verb = model.linkState == .connected ? "Switch to" : "Connect to"
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                if !others.isEmpty { Text(verb).font(.system(size: 13.5, weight: .semibold)) }
                Spacer()
                Button {
                    model.browse()
                } label: {
                    HStack(spacing: 4) {
                        Text("All locations")
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                    }
                    .font(.system(size: 13.5, weight: .semibold)).foregroundStyle(p.accent)
                }.buttonStyle(Tap())
            }.frame(height: 18)
            HStack(spacing: 12) {
                ForEach(others) { LocationButton(model: model, server: $0, verb: verb) }
                // Keep one width, however few there are.
                ForEach(others.count..<max(3, others.count), id: \.self) { _ in
                    Color.clear.frame(maxWidth: .infinity)
                }
            }.frame(height: 48).smoothly(Motion.settle, others.map(\.id))
        }
    }
}

/// One click connects to a location, or switches to it.
private struct LocationButton: View {
    let model: AppModel
    let server: Server
    let verb: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Paint(scheme)
        let code = model.prefs.region(for: server)
        let name = Regions.name(code)
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        Button {
            model.connect(to: server.id)
        } label: {
            HStack(spacing: 8) {
                Flag(code: code)
                Text(name).font(.system(size: 14, weight: .medium)).lineLimit(1).minimumScaleFactor(0.78)
                Spacer(minLength: 0)
                if server.latency != nil {
                    Text(server.delayText).font(.system(size: 12.5)).monospacedDigit()
                        .foregroundStyle(server.latency == 0 ? p.red : p.muted).fixedSize()
                        .contentTransition(.numericText()).smoothly(Motion.settle, server.latency)
                }
            }
            .padding(.horizontal, 12).frame(maxWidth: .infinity).frame(height: 48)
            .background(p.paper, in: shape).overlay(shape.strokeBorder(p.line, lineWidth: 1)).hoverFill(shape)
        }
        .buttonStyle(Tap()).disabled(model.busy)
        .help("\(verb) \(model.quickTitle(for: server))")
        .accessibilityLabel("\(verb) \(name)").accessibilityValue(server.latency == nil ? "" : server.delayText)
    }
}
