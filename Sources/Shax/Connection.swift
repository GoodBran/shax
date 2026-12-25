import Charts
import ShaxKit
import SwiftUI

struct ConnectionView: View {
    @Bindable var model: AppModel
    @State private var confirmDisconnect = false
    @State private var editingPort = false

    private func changeConnection(_ on: Bool) {
        if !on && model.sharing { confirmDisconnect = true } else { model.setConnected(on) }
    }

    var body: some View {
        Group {
            if model.empty {
                AddPrompt(model: model)
            } else {
                Pane {
                    header
                    if !model.hasEngine { EngineNotice() }
                    RowGroup {
                        if let server = model.selected {
                            serverChoice(server)
                            Divider().padding(.leading, 33)
                        }
                        configuration
                        Divider().padding(.leading, 33)
                        routing
                    }
                    endpoint
                }
                .toolbar {
                    if model.header != .settings {
                        Button("Connection Details", systemImage: "info.circle") { model.panel = .details }
                            .help("Connection Details")
                    }
                }
            }
        }
        .confirmStopSharing(model, when: $confirmDisconnect)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !model.isDemo { model.helperEnabled = NetworkHelper.enabled }
        }
    }

    @ViewBuilder private var header: some View {
        switch model.header {
        case .overview:
            StatusOverview(model: model) { changeConnection(!model.connected) }
        case .settings:
            RowGroup {
                ServiceRow(
                    symbol: "network", tint: .blue, name: model.selectedFeed?.name ?? "Shax Proxy",
                    status: model.status,
                    enabled: Binding(get: { model.connected }, set: { changeConnection($0) }),
                    infoLabel: "Connection Details"
                ) { model.panel = .details }
                .padding(.vertical, 12)
                .disabled(model.busy)
                if model.connected {
                    Divider()
                    Activity(model: model).padding(.vertical, 12)
                }
            }
        default:
            RowGroup {
                ConnectionHeader(model: model) { changeConnection(!model.connected) }
                    .disabled(model.busy)
                if model.connected {
                    Divider()
                    Activity(model: model).padding(.vertical, 12)
                }
            }
        }
    }

    private func serverChoice(_ server: Server) -> some View {
        Button {
            model.page = .servers
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "server.rack")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.tint).frame(width: 21)
                VStack(alignment: .leading, spacing: 3) {
                    Text(server.location).font(.system(size: 14, weight: .semibold))
                    Text([model.selectedFeed?.name, server.transport].compactMap { $0 }.joined(separator: " · "))
                        .font(.callout).foregroundStyle(.secondary)
                }
                .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if server.latency != nil { ServerDelay(server: server, showIcon: true) }
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Choose a server")
        .accessibilityHint("Opens Servers")
    }

    private var modeHint: String? {
        switch model.mode {
        case .local: "Only apps you configure"
        case .system: model.connected ? nil : "Uses your current network service"
        case .tun: model.connected ? nil : "Disconnect other VPNs first"
        }
    }

    private var configuration: some View {
        HStack(spacing: 10) {
            RowTitle(title: "Proxy Mode", symbol: "network", detail: modeHint)
            Spacer(minLength: 0)
            if model.connected {
                lockedValue(model.mode.rawValue)
            } else {
                if !model.isDemo, model.mode != .local, !model.helperEnabled {
                    Button("Set Up…") { model.panel = .networkHelper }
                        .help("Set up the network helper").disabled(model.busy)
                }
                Picker("Proxy Mode", selection: $model.prefs.mode) {
                    ForEach(Mode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                }
                .labelsHidden().fixedSize().disabled(model.busy)
                .help(model.prefs.mode.explanation)
            }
        }
        .padding(.vertical, 11).frame(minHeight: 47)
    }

    private var routing: some View {
        HStack {
            RowTitle(title: "Routing", symbol: "arrow.triangle.branch")
            Spacer()
            if model.connected {
                lockedValue(model.prefs.policy.rawValue)
            } else {
                Picker("Routing", selection: $model.prefs.policy) {
                    ForEach(Policy.allCases, id: \.self) { policy in Text(policy.rawValue).tag(policy) }
                }
                .labelsHidden().fixedSize().disabled(model.busy)
            }
        }
        .frame(minHeight: 47)
    }

    private func lockedValue(_ text: String) -> some View {
        HStack(spacing: 6) {
            Text(text)
            Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.tertiary)
        }
        .foregroundStyle(.secondary)
        .help("Disconnect to edit")
        .accessibilityHint("Disconnect to edit")
    }

    private var endpoint: some View {
        RowGroup {
            HStack(spacing: 10) {
                RowTitle(title: "HTTP & SOCKS5", symbol: "cable.connector")
                Spacer(minLength: 0)
                CopyAddress(address: model.localAddress)
                if !model.connected {
                    Button("Edit Port", systemImage: "pencil") { editingPort = true }
                        .buttonStyle(.borderless).labelStyle(.iconOnly).disabled(model.busy)
                        .font(.system(size: 14)).help("Edit port")
                        .popover(isPresented: $editingPort) { PortEditor(model: model) }
                }
            }
            .frame(minHeight: 48)
            if !PortEditor.range.contains(model.prefs.port) {
                Text("Choose a port from 1024 to 65535.").foregroundStyle(.orange).padding(.bottom, 10)
            }
        }
    }
}

struct PortEditor: View {
    let model: AppModel
    static let range = 1024...65535
    @State private var input: String
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel) {
        self.model = model
        _input = State(initialValue: String(model.prefs.port))
    }

    static func port(from text: String) -> Int? {
        guard text.allSatisfy(\.isNumber), let port = Int(text), range.contains(port) else { return nil }
        return port
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Proxy Port").font(.headline)
            TextField("Port", text: $input, prompt: Text("1024–65535")).labelsHidden()
            if Self.port(from: input) == nil {
                Text("Enter a number from 1024 to 65535.").font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    guard let port = Self.port(from: input), !model.locked else { return }
                    model.prefs.port = port
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(Self.port(from: input) == nil || model.locked)
            }
        }
        .padding(16).frame(width: 244)
    }
}

private struct StatusOverview: View {
    let model: AppModel
    let toggle: () -> Void
    @Environment(\.colorScheme) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var state: String {
        if let operation = model.operation { return operation }
        if !model.connected { return "Disconnected" }
        if model.sharing { return "Sharing" }
        return model.mode == .local ? "Proxy Running" : "Connected"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                if model.busy {
                    ProgressView().controlSize(.small)
                } else {
                    StateLight(on: model.connected)
                }
                Text(state).font(.system(size: 23, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.78)
                Spacer(minLength: 2)
                Group {
                    if model.connected {
                        Button("Disconnect", action: toggle).buttonStyle(.glass)
                    } else {
                        Button("Connect", action: toggle).buttonStyle(.glassProminent)
                    }
                }
                .controlSize(.large)
                .disabled(model.busy || !model.hasEngine)
            }
            .padding(.leading, 4)
            if model.connected {
                Activity(model: model).padding(.top, 16)
            } else {
                Color.clear.frame(height: 72)
            }
        }
        .padding(20)
        .background {
            ZStack(alignment: .bottom) {
                LinearGradient(
                    colors: [.blue.opacity(appearance == .dark ? 0.18 : 0.065),
                             .cyan.opacity(appearance == .dark ? 0.085 : 0.045)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
                if !model.connected {
                    Ribbon().frame(height: 96).accessibilityHidden(true)
                }
            }
        }
        .clipShape(.rect(cornerRadius: 21))
        .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(.blue.opacity(0.12), lineWidth: 0.8))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.connected)
    }
}

/// Static folds in the idle header echo the app icon. Only live samples draw a graph.
private struct Ribbon: View {
    var body: some View {
        Canvas { context, size in
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { .init(x: x * size.width, y: y * size.height) }
            var far = Path()
            far.move(to: p(0, 0.16))
            far.addCurve(to: p(1, 0.54), control1: p(0.33, 1.18), control2: p(0.58, 0.10))
            far.addLine(to: p(1, 1))
            far.addLine(to: p(0, 1))
            far.closeSubpath()
            context.fill(far, with: .linearGradient(Gradient(colors: [.blue.opacity(0.26), .cyan.opacity(0.08)]),
                                                    startPoint: p(0, 0.4), endPoint: p(0.86, 1)))
            var front = Path()
            front.move(to: p(0, 0.64))
            front.addCurve(to: p(1, 0.04), control1: p(0.37, 1.52), control2: p(0.65, 0.28))
            front.addCurve(to: p(0, 0.88), control1: p(0.68, 0.62), control2: p(0.45, 1.57))
            front.closeSubpath()
            context.fill(front, with: .linearGradient(
                Gradient(colors: [.blue.opacity(0.08), .cyan.opacity(0.44), .blue.opacity(0.16)]),
                startPoint: p(0, 1), endPoint: p(1, 0)))
            var fold = Path()
            fold.move(to: p(0, 0.24))
            fold.addCurve(to: p(1, 0.81), control1: p(0.42, -0.02), control2: p(0.48, 1.5))
            fold.addLine(to: p(1, 1))
            fold.addLine(to: p(0, 1))
            fold.closeSubpath()
            context.fill(fold, with: .linearGradient(
                Gradient(colors: [.cyan.opacity(0.14), .blue.opacity(0.30), .indigo.opacity(0.12)]),
                startPoint: p(0, 0), endPoint: p(1, 1)))
        }
    }
}

private struct Activity: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 14) {
            if model.trafficExpanded {
                TrafficPlot(rates: model.rates)
            }
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    model.trafficExpanded.toggle()
                }
            } label: {
                HStack(spacing: 16) {
                    rate("Download", "arrow.down", .blue, model.rates.last?.down ?? 0)
                    rate("Upload", "arrow.up", .teal, model.rates.last?.up ?? 0)
                    Spacer(minLength: 0)
                    if let start = model.started {
                        HStack(spacing: 5) {
                            Image(systemName: "clock")
                            Text(start, style: .timer).monospacedDigit().fixedSize()
                        }
                        .foregroundStyle(.secondary)
                    }
                    Image(systemName: model.trafficExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.bold()).foregroundStyle(.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.85)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.trafficExpanded ? "Hide traffic graph" : "Show the last 60 seconds")
            .accessibilityHint(model.trafficExpanded ? "Collapse traffic" : "Show the last 60 seconds")
        }
    }

    private func rate(_ title: String, _ icon: String, _ color: Color, _ value: Double) -> some View {
        // Match the menu bar and Quick Controls so one speed never appears in two formats.
        let speed = Rates.speed(value)
        return HStack(spacing: 4) {
            Image(systemName: icon).fontWeight(.semibold).foregroundStyle(color)
            Text(speed).monospacedDigit()
        }
        .accessibilityElement(children: .combine).accessibilityLabel("\(title), \(speed)")
        .help(title)
    }
}

struct TrafficPlot: View {
    let rates: [Rates]
    var compact = false

    var body: some View {
        Chart {
            trace("Download", .blue, \.down)
            trace("Upload", .teal, \.up)
        }
        .chartXScale(domain: 0...59)
        .chartYScale(domain: 0...max(1024, rates.map { max($0.down, $0.up) }.max() ?? 0))
        .chartXAxis(.hidden).chartYAxis(.hidden)
        .frame(height: compact ? 23 : 64)
        .accessibilityLabel("Network speeds over the last minute")
    }

    @ChartContentBuilder
    private func trace(_ title: String, _ color: Color, _ key: KeyPath<Rates, Double>) -> some ChartContent {
        ForEach(0..<rates.count, id: \.self) { i in
            let x = i + 60 - rates.count
            let y = rates[i][keyPath: key]
            if !compact {
                AreaMark(
                    x: .value("Second", x), yStart: .value("Baseline", 0), yEnd: .value("Bytes/s", y),
                    series: .value("Direction", title)
                )
                .foregroundStyle(
                    .linearGradient(
                        colors: [color.opacity(0.20), color.opacity(0.01)],
                        startPoint: .top, endPoint: .bottom)
                )
                .interpolationMethod(.monotone)
            }
            LineMark(x: .value("Second", x), y: .value("Bytes/s", y), series: .value("Direction", title))
                .lineStyle(.init(lineWidth: compact ? 1.3 : 1.7)).foregroundStyle(color).interpolationMethod(.monotone)
        }
    }
}

struct ConnectionDetails: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SheetTitle(title: "Connection Details", symbol: "network")
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 10) {
                row("Subscription", model.selectedFeed?.name ?? "—")
                row("Server", model.selected?.location ?? "None")
                row("Protocol", model.selected?.transport ?? "—")
                row("Latency", model.selected?.delayText ?? "—")
                row("Mode", model.mode.rawValue)
                row("Routing", model.prefs.policy.rawValue)
                row("Gateway", model.sharing ? model.address : "Off")
                row("HTTP / SOCKS5", model.localAddress)
            }
            FieldHint(text: model.mode.explanation)
            FieldHint(text: "Use Test Latency in Servers to check the remote connection.")
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 414)
    }
    private func row(_ name: String, _ value: String) -> some View {
        GridRow {
            Text(name).foregroundStyle(.secondary)
            Text(value).lineLimit(2).textSelection(.enabled)
        }
    }
}
