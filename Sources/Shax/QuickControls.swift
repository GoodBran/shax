import ShaxKit
import SwiftUI

extension AppModel {
    var appName: String { isDemo ? "Span Demo" : "Span" }
    var menuStatus: String {
        // Stay on the reason for the interruption while the old session cleans up.
        if loss != nil, !busy || connected { return "Connection lost" }
        if let operation { return operation }
        if !hasEngine { return "Engine unavailable" }
        if empty { return appName }
        if sharing { return "Sharing" }
        if !connected { return "Disconnected" }
        return mode == .local ? "Listening" : "Connected"
    }
    static let lossNote = "Your apps aren’t using the proxy"
}

struct QuickControls: View {
    @Bindable var model: AppModel
    @Bindable var options: MenuBarOptions
    let toggle: () -> Void
    let open: (Page?) -> Void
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
                Action(name: "Set Up \(model.appName)", kind: .primary) { open(.connection) }.padding(19)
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
        }.frame(width: QuickCard.width).fixedSize(horizontal: false, vertical: true)
            .smoothly(Motion.settle, model.linkState).smoothly(Motion.settle, model.problem)
            .smoothly(Motion.settle, model.otherServers.map(\.id))
    }

    private var overview: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 14)
            if model.linkState == .lost {
                Button(action: toggle) {
                    Text(model.toggleTitle).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).frame(height: 40).background(Color(0x0067E9), in: Capsule())
                        .hoverFill(Capsule(), .white.opacity(0.13))
                }.buttonStyle(Tap()).dimsWhenDisabled().disabled(!model.canToggleConnection)
                    .padding(.horizontal, 16).padding(.bottom, 14).transition(.swap)
            } else if model.linkState == .connected {
                speeds.padding(.horizontal, 16).padding(.bottom, 14).transition(.swap)
            } else {
                let modes: [Mode] = [.tun, .system, .local]
                Tabs(names: modes.map(\.rawValue), selected: modes.firstIndex(of: model.mode) ?? 0, width: 98) {
                    i in model.prefs.mode = modes[i]
                }.disabled(model.busy || model.panel != nil).padding(.bottom, 14).transition(.swap)
            }
            Line()
            if !model.otherServers.isEmpty {
                locations
                Line()
            }
            HStack {
                link(model.sharing ? "Gateway" : "Share") { open(.gateway) }
                Spacer()
                link("Settings") { open(.settings) }
                Spacer()
                link("Open \(model.appName)") { open(.connection) }
            }.padding(.horizontal, 10).padding(.vertical, 8)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            MergeMark(state: model.linkState, size: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.menuStatus).font(.system(size: 16, weight: .semibold))
                Text(model.linkState == .lost ? AppModel.lossNote : place).font(.system(size: 13))
                    .foregroundStyle(p.muted).minimumScaleFactor(0.85).truncationMode(.middle)
            }.lineLimit(1).contentTransition(.opacity).smoothly(Motion.hover, model.linkState)
            Spacer(minLength: 0)
            if let loss = model.loss {
                // Line the glyph up with the edge, not its larger click target.
                LossControls(model: model, loss: loss).padding(.trailing, -10).transition(.swap)
            } else {
                // Turning it off while connecting cancels.
                Toggle(
                    "Connection",
                    isOn: Binding(
                        get: { model.linkState == .connected || model.linkState == .connecting }, set: { _ in toggle() })
                )
                .toggleStyle(PillSwitch())
                .disabled(!model.canToggleConnection).help(model.toggleTitle).transition(.swap)
            }
        }.frame(height: 40)
    }

    private var place: String {
        let name = Regions.name(model.regionCode)
        guard let city = model.selected?.city, city != name else { return name }
        return "\(name)  ·  \(city)"
    }

    private var speeds: some View {
        let latest = model.rates.last ?? .zero
        return VStack(spacing: 10) {
            Button {
                open(.connection)
                if model.panel == nil { model.panel = .details }
            } label: {
                HStack(spacing: 10) {
                    speed("Download", latest.down)
                    speed("Upload", latest.up)
                }
            }.buttonStyle(Tap()).help("Connection details")
            if model.mode == .local {
                HStack {
                    Text("HTTP & SOCKS5").foregroundStyle(p.muted)
                    Spacer()
                    CopyAddress(address: model.localAddress)
                }.padding(.horizontal, 4)
            }
        }
    }

    private func speed(_ name: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.system(size: 12)).foregroundStyle(p.muted)
            Text(Rates.speed(value)).font(.system(size: 16, weight: .semibold)).monospacedDigit()
                .contentTransition(.numericText(value: value)).smoothly(Motion.settle, value)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 8)
        .background(p.wash, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .hoverFill(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var locations: some View {
        let counts = Dictionary(grouping: model.servers, by: model.prefs.region).mapValues(\.count)
        let verb = model.linkState == .connected ? "Switch to" : "Connect to"
        return VStack(alignment: .leading, spacing: 0) {
            let title = model.linkState == .lost ? "Or connect to" : verb
            Text(title).font(.system(size: 12, weight: .semibold))
                .id(title).transition(.swap).foregroundStyle(p.muted).padding(.horizontal, 12).padding(.vertical, 4)
            ForEach(model.otherServers) { server in
                let code = model.prefs.region(for: server)
                let count = counts[code] ?? 1
                LocationRow(
                    code: code, name: Regions.name(code), latency: server.latency, height: 50
                ) {
                    model.connect(to: server.id)
                } detail: {
                    Text(count == 1 ? "1 server" : "\(count) servers")
                } trailing: { _ in
                }.help("\(verb) \(model.quickTitle(for: server))")
            }.disabled(model.busy || model.panel != nil || !model.hasEngine)
        }.padding(8)
    }

    private func link(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name).font(.system(size: 13.5, weight: .medium)).padding(.horizontal, 10).frame(height: 32)
                .hoverFill(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }.buttonStyle(Tap())
    }
}
