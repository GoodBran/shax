import ShaxKit
import SwiftUI

extension AppModel {
    var appName: String { isDemo ? "Span Demo" : "Span" }
    var menuStatus: String {
        if let operation { return operation }
        if !hasEngine { return "Engine unavailable" }
        if empty { return appName }
        if sharing { return "Sharing" }
        if !connected { return "Disconnected" }
        return mode == .local ? "Listening" : "Connected"
    }
}

struct QuickControls: View {
    @Bindable var model: AppModel
    @Bindable var options: MenuBarOptions
    let toggle: () -> Void
    let open: (Page?) -> Void
    @State private var picking = false
    @Environment(\.colorScheme) private var scheme
    private var p: Paint { Paint(scheme) }
    static func elapsed(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int(seconds) / 60)
        if minutes == 0 { return "<1m" }
        return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.empty {
                AppMark(size: 58).padding(.top, 26)
                Text(model.menuStatus).font(.title3.bold()).padding(.top, 12)
                Action(name: "Set Up \(model.appName)…", kind: .primary) { open(.connection) }.padding(19)
            } else if picking {
                picker
            } else {
                overview
            }
            if let problem = model.problem, model.panel == nil {
                Line()
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                    Text(problem).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    SymbolButton(symbol: "xmark", label: "Dismiss", size: 11) { model.problem = nil }
                }.font(.callout).padding(13)
            }
        }.frame(width: 338).fixedSize(horizontal: false, vertical: true)
    }

    private var overview: some View {
        VStack(spacing: 0) {
            Button {
                picking = true
            } label: {
                MapArea(code: model.regionCode, w: 338, h: 155, large: true)
                    .saturation(model.connected ? 1 : 0.45)
                    .overlay(alignment: .leading) {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 7) {
                                Text(Regions.name(model.regionCode)).font(.system(size: 24, weight: .semibold))
                                    .tracking(-0.45)
                                    .lineLimit(1).minimumScaleFactor(0.66)
                                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                            }.frame(maxWidth: 166, alignment: .leading).foregroundStyle(p.title)
                            Text(model.serverLine).font(.system(size: 12.5, weight: .medium)).foregroundStyle(
                                p.subtitle
                            )
                            .lineLimit(1).truncationMode(.middle).frame(maxWidth: 164, alignment: .leading)
                        }.padding(.leading, 18).padding(.top, 12)
                    }
            }.buttonStyle(.plain).help("Switch server")
                .overlay(alignment: .topTrailing) {
                    SymbolButton(symbol: "gearshape", label: "Settings", size: 15, background: p.glass) {
                        open(.settings)
                    }.padding(10)
                }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    StatusLight(on: model.connected)
                    Text(model.menuStatus).font(.system(size: 15, weight: .semibold))
                    Spacer()
                    if let start = model.started {
                        TimelineView(.everyMinute) { context in
                            Text(
                                Self.elapsed(context.date.timeIntervalSince(start)) + "  ·  "
                                    + (model.selected?.delayText ?? "—"))
                        }.foregroundStyle(p.muted)
                    } else {
                        Text(model.mode.rawValue).foregroundStyle(p.muted)
                    }
                }.frame(height: 51)
                Line()
                if model.connected {
                    traffic
                } else {
                    let modes: [Mode] = [.tun, .system, .local]
                    Tabs(names: modes.map(\.rawValue), selected: modes.firstIndex(of: model.mode) ?? 0, width: 96) {
                        i in model.prefs.mode = modes[i]
                    }
                    .disabled(model.busy || model.panel != nil).padding(.vertical, 20)
                }
                Line()
                HStack {
                    Button {
                        open(.gateway)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "personalhotspot").foregroundStyle(p.accent)
                            Text(model.sharing ? model.gatewayStatus : "Share Connection")
                            Spacer()
                            NextArrow()
                        }.frame(height: 48)
                    }.buttonStyle(Tap())
                    Menu("More", systemImage: "ellipsis.circle") {
                        Toggle("Show Speeds in Menu Bar", isOn: $options.showSpeeds)
                        Button("Quit \(model.appName)") { NSApp.terminate(nil) }
                    }.labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden)
                        .fixedSize().font(.system(size: 16)).foregroundStyle(.secondary).help("More")
                }
                Line()
                HStack(spacing: 11) {
                    Action(name: "Open \(model.appName)", wide: 141) { open(.connection) }
                    Action(
                        name: model.toggleTitle, kind: model.connected ? .strong : .primary, wide: 147,
                        enabled: model.canToggleConnection, perform: toggle)
                }.padding(.top, 16).padding(.bottom, 19)
            }.padding(.horizontal, 19)
        }
    }

    private var traffic: some View {
        let latest = model.rates.last ?? .zero
        return VStack(spacing: 10) {
            Button {
                open(.connection)
                if model.panel == nil { model.panel = .details }
            } label: {
                VStack(spacing: 12) {
                    HStack {
                        Label(Rates.speed(latest.down), systemImage: "arrow.down.circle.fill").foregroundStyle(p.accent)
                        Spacer()
                        Label(Rates.speed(latest.up), systemImage: "arrow.up.circle.fill").foregroundStyle(p.green)
                    }.font(.system(size: 13, weight: .medium))
                    if model.trafficExpanded { TrafficPlot(rates: model.rates).allowsHitTesting(false) }
                }
            }.buttonStyle(Tap()).help("Connection details")
            if model.mode == .local {
                HStack {
                    Text("HTTP & SOCKS5")
                    Spacer()
                    CopyAddress(address: model.localAddress)
                }
            }
        }.padding(.vertical, 16)
    }

    private var picker: some View {
        let editable = !model.busy && model.panel == nil && model.hasEngine
        return VStack(spacing: 0) {
            HStack {
                SymbolButton(symbol: "chevron.left", label: "Back", size: 13, background: p.wash) { picking = false }
                Spacer()
                Text("Quick Switch").font(.system(size: 15, weight: .semibold))
                Spacer()
                if model.busy {
                    ProgressView().controlSize(.small)
                } else {
                    SymbolButton(
                        symbol: "waveform.path.ecg", label: "Test Latency", size: 13, background: p.wash,
                        action: model.testLatency
                    )
                    .disabled(!editable)
                }
            }.frame(height: 54)
            ForEach(model.quickServers) { server in
                let code = model.prefs.region(for: server)
                let on = model.selected?.id == server.id
                Line()
                Button {
                    if !on { model.pick(server.id) }
                    picking = false
                } label: {
                    HStack(spacing: 12) {
                        MapArea(code: code, w: 85, h: 60).clipShape(RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(Regions.name(code)).font(.system(size: 15, weight: .medium))
                            Text(server.city).foregroundStyle(p.muted)
                            let name =
                                model.prefs.feeds.first { server.id.hasPrefix($0.prefix) }?.name ?? server.transport
                            Text("\(name)  ·  \(server.delayText)").font(.system(size: 12)).foregroundStyle(p.muted)
                        }.lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if on { Image(systemName: "checkmark").fontWeight(.bold).foregroundStyle(p.accent) }
                    }.frame(height: 85)
                }.buttonStyle(Tap()).disabled(!editable).help(model.quickTitle(for: server))
                    .accessibilityAddTraits(on ? .isSelected : [])
            }
            Line()
            Action(name: "All Locations", symbol: "globe", wide: 298, enabled: model.panel == nil) { open(.servers) }
                .padding(.vertical, 17)
        }.padding(.horizontal, 19)
    }
}
