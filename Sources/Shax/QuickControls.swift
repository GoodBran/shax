import ShaxKit
import SwiftUI

extension AppModel {
    var appName: String { isDemo ? "Shax Demo" : "Shax" }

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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if picking && !model.empty {
                    picker.transition(.move(edge: .trailing).combined(with: .opacity))
                } else {
                    overview.transition(.move(edge: .leading).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: picking)
            .clipped()
            if let problem = model.problem, model.panel == nil {
                Divider()
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                    Text(problem).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Dismiss", systemImage: "xmark") { model.problem = nil }
                        .labelStyle(.iconOnly)
                }
                .font(.callout).padding(.vertical, 10)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16).padding(.vertical, 4)
        .frame(width: 288)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var overview: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                AppMark(size: 31)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.menuStatus).font(.system(size: 15, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.85)
                    if let start = model.started {
                        TimelineView(.periodic(from: start, by: 60)) { context in
                            let session = Self.elapsed(context.date.timeIntervalSince(start))
                            Text("\(model.sharing ? "Gateway" : model.mode.rawValue) · \(session)")
                        }
                        .font(.callout).foregroundStyle(.secondary)
                    } else if model.isDemo {
                        Text("Simulated network").font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 2)
                if !model.empty {
                    Toggle("Connection", isOn: Binding(get: { model.connected }, set: { _ in toggle() }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small).disabled(!model.canToggleConnection)
                        .help("Option-click the menu bar icon to toggle the connection")
                }
            }
            .frame(height: 56)
            Divider()
            if !model.empty {
                server
                context.frame(height: 28).padding(.bottom, 8)
                Divider()
            }
            HStack {
                Button(model.empty ? "Set Up \(model.appName)…" : "Open \(model.appName)") {
                    open(model.empty ? .connection : nil)
                }
                .frame(height: 32)
                Spacer()
                Menu("More", systemImage: "ellipsis.circle") {
                    Toggle("Show Speeds in Menu Bar", isOn: $options.showSpeeds)
                    Divider()
                    Button("Gateway…") { open(.gateway) }.disabled(model.panel != nil)
                    Button("Quit \(model.appName)") { NSApp.terminate(nil) }
                }
                .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden)
                .fixedSize().font(.system(size: 16)).foregroundStyle(.secondary).help("More")
            }
            .frame(height: 38)
        }
    }

    static func elapsed(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int(seconds) / 60)
        if minutes == 0 { return "<1m" }
        return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
    }

    private var server: some View {
        Button { picking = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "server.rack")
                    .font(.system(size: 16, weight: .medium)).foregroundStyle(.secondary).frame(width: 20)
                if let selected = model.selected {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(selected.city).fontWeight(.medium)
                        Text([model.selectedFeed?.name, selected.transport].compactMap { $0 }.joined(separator: " · "))
                            .foregroundStyle(.secondary).font(.callout)
                    }
                    .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if selected.latency != nil { ServerDelay(server: selected).font(.callout) }
                } else {
                    Text("Choose Server")
                    Spacer()
                }
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }
            .frame(height: 52).contentShape(Rectangle())
        }
        .buttonStyle(TrayRow()).disabled(model.busy || model.panel != nil)
        .help("Switch server").accessibilityHint("Show recent servers")
    }

    @ViewBuilder private var context: some View {
        if !model.connected {
            HStack(spacing: 10) {
                Image(systemName: "network").font(.system(size: 16)).frame(width: 20).foregroundStyle(.secondary)
                Text("Proxy Mode")
                Spacer(minLength: 0)
                Picker("Proxy Mode", selection: $model.prefs.mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).buttonStyle(.automatic).controlSize(.small).fixedSize()
                .disabled(model.locked || model.panel != nil)
                .help(model.isDemo ? "Simulated proxy mode" : model.prefs.mode.explanation)
            }
        } else if model.sharing {
            Button { open(.gateway) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "wifi.router").frame(width: 20).foregroundStyle(.secondary)
                    Text(model.connectedCount == 1 ? "1 device allowed" : "\(model.connectedCount) devices allowed")
                    Spacer()
                    Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
                }
                .frame(height: 28).contentShape(Rectangle())
            }
            .buttonStyle(TrayRow())
        } else if model.mode == .local {
            HStack(spacing: 4) {
                Text("HTTP & SOCKS5").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                CopyAddress(address: model.localAddress)
            }.font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.9)
        } else {
            let latest = model.rates.last ?? .zero
            HStack(spacing: 10) {
                speed("Download", "arrow.down", .blue, latest.down)
                speed("Upload", "arrow.up", .teal, latest.up)
                Spacer(minLength: 0)
                TrafficPlot(rates: model.rates, compact: true).frame(width: 74)
            }
        }
    }

    private func speed(_ direction: String, _ symbol: String, _ color: Color, _ value: Double) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).foregroundStyle(color).fontWeight(.bold)
            Text(Rates.speed(value)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
        }
        .font(.system(size: 12, weight: .medium))
        .accessibilityElement(children: .ignore).accessibilityLabel("\(direction), \(Rates.speed(value))")
    }

    private var picker: some View {
        let choices = model.quickServers
        let editable = !model.busy && model.panel == nil && model.hasEngine
        return VStack(spacing: 0) {
            HStack {
                Button { picking = false } label: {
                    Label("Servers", systemImage: "chevron.left").font(.system(size: 14, weight: .semibold))
                }
                .accessibilityLabel("Back")
                Spacer()
                if model.busy {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Test Latency", systemImage: "arrow.clockwise") { model.testLatency() }
                        .labelStyle(.iconOnly).foregroundStyle(.secondary).disabled(!editable)
                        .help(model.isDemo ? "Refresh sample delays" : "Test each server via www.gstatic.com")
                }
            }.frame(height: 36)
            Divider()
            VStack(spacing: 0) {
                ForEach(choices) { server in
                    let repeated = choices.contains { $0.city == server.city && $0.id != server.id }
                    let title = repeated ? model.quickTitle(for: server) : server.city
                    choice(title, server: server)
                }
            }
            .disabled(!editable).padding(.vertical, 3)
            Divider()
            Button { open(.servers) } label: {
                HStack {
                    Text("All Servers…")
                    Spacer()
                    Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
                }.frame(height: 38).contentShape(Rectangle())
            }.buttonStyle(TrayRow()).disabled(model.panel != nil)
        }
    }

    private func choice(_ title: String, server: Server) -> some View {
        let selected = model.selected?.id == server.id
        return Button {
            if !selected { model.pick(server.id) }
            picking = false
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.tint).frame(width: 13).opacity(selected ? 1 : 0)
                Text(title).lineLimit(1).truncationMode(.middle).fontWeight(selected ? .medium : .regular)
                Spacer(minLength: 0)
                ServerDelay(server: server).font(.callout)
            }
            .frame(height: 34).contentShape(Rectangle())
        }
        .buttonStyle(TrayRow()).accessibilityAddTraits(selected ? .isSelected : [])
        .help(model.quickTitle(for: server))
    }
}

private struct TrayRow: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration)
    }

    private struct Row: View {
        let configuration: ButtonStyleConfiguration
        @State private var hover = false
        var body: some View {
            configuration.label
                .background {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(.primary.opacity(configuration.isPressed ? 0.13 : hover ? 0.07 : 0))
                        .padding(.horizontal, -7)
                }
                .onHover { hover = $0 }
        }
    }
}
