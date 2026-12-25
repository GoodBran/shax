import ShaxKit
import SwiftUI

@main
struct ShaxApp: App {
    @State private var model = AppModel.live()
    @State private var searchRequest = 0

    var body: some Scene {
        @Bindable var preview = model
        Window("Shax", id: "main") {
            MainView(model: model, searchRequest: searchRequest)
                .frame(minWidth: 698, minHeight: 528)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) {
                    _ in model.shutdown()
                }
                .task {
                    #if DEBUG
                        if IllustrationExport.isRunning {
                            await IllustrationExport.run(model)
                        }
                    #endif
                }
        }
        .defaultSize(width: 780, height: 566)
        .windowResizability(.contentMinSize)
        .commands {
            SidebarCommands()
            CommandGroup(after: .textEditing) {
                Button("Search Sidebar") { searchRequest += 1 }
                    .keyboardShortcut("f")
                    .disabled(model.panel != nil)
            }
            CommandGroup(after: .sidebar) {
                Picker("Connection Header", selection: $preview.header) {
                    ForEach(ConnectionHeaderStyle.allCases, id: \.self) { style in
                        Text(style.rawValue).tag(style)
                    }
                }
                .pickerStyle(.menu)
            }
            CommandGroup(replacing: .newItem) {
                Button("Add Subscription…") {
                    model.page = .subscriptions
                    model.panel = .addSubscription
                }
                .keyboardShortcut("n")
                .disabled(model.locked || model.panel != nil || !model.hasEngine)
            }
            CommandMenu("Navigate") {
                ForEach(Array(Page.allCases.enumerated()), id: \.offset) { index, page in
                    Button(page.rawValue) { model.page = page }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                }
            }
        }
        MenuBarExtra {
            QuickControls(model: model)
        } label: {
            let status = model.connected ? "Shax, connected" : "Shax, disconnected"
            Image(nsImage: ShaxMenuIcon.image(connected: model.connected))
                .renderingMode(.template)
                .accessibilityLabel(status)
                .help(status)
        }
        .menuBarExtraStyle(.window)
    }
}

struct MainView: View {
    @Bindable var model: AppModel
    let searchRequest: Int
    @State private var showAppInfo = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var columns: NavigationSplitViewVisibility = .all

    private var results: [Page] {
        Page.allCases.filter { model.matches($0, search: query) }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            List(selection: $model.page) {
                ForEach(results) { page in
                    Label {
                        Text(page.rawValue)
                    } icon: {
                        Image(systemName: page.icon)
                            .font(.system(size: 15, weight: .medium))
                            .symbolRenderingMode(.hierarchical)
                    }
                    .padding(.vertical, 5)
                    .tag(page)
                }
            }
            .overlay {
                if results.isEmpty {
                    Text("No Results").foregroundStyle(.secondary)
                }
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .top, spacing: 4) { identity }
            .safeAreaInset(edge: .bottom) { search }
            .onChange(of: model.page) { clearSearch() }
            .navigationSplitViewColumnWidth(min: 190, ideal: 205, max: 265)
        } detail: {
            let page = model.page ?? .connection
            Group {
                switch page {
                case .connection: ConnectionView(model: model)
                case .servers: ServersView(model: model)
                case .subscriptions: SubscriptionsView(model: model)
                case .gateway: GatewayView(model: model)
                case .rules: RulesView(model: model)
                }
            }
            .formStyle(.grouped)
            .frame(minWidth: 472, maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(page.rawValue)
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button("Back", systemImage: "chevron.left", action: model.goBack)
                        .disabled(!model.canGoBack)
                        .keyboardShortcut("[")
                    Button("Forward", systemImage: "chevron.right", action: model.goForward)
                        .disabled(!model.canGoForward)
                        .keyboardShortcut("]")
                }
            }
        }
        .onChange(of: searchRequest) {
            columns = .all
            searchFocused = true
        }
        .sheet(item: $model.panel) { panel in
            switch panel {
            case .addSubscription: AddSubscription(model: model)
            case .importProfile(let url): AddSubscription(model: model, file: url)
            case .addDevice: AddDevice(model: model)
            case .deviceSetup: SetupGuide(model: model)
            case .addRule: AddRule(model: model)
            case .details: ConnectionDetails(model: model)
            }
        }
        .alert(
            "Shax",
            isPresented: Binding(
                get: { model.problem != nil && model.panel == nil },
                set: { if !$0 { model.problem = nil } })
        ) {
            Button("OK") { model.problem = nil }
        } message: {
            Text(model.problem ?? "")
        }
    }

    private func clearSearch() {
        query = ""
        searchFocused = false
    }

    private var search: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search", text: $query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit {
                    if let first = results.first { model.page = first }
                    clearSearch()
                }
                .onKeyPress(.escape) {
                    clearSearch()
                    return .handled
                }
            if !query.isEmpty {
                Button("Clear Search", systemImage: "xmark.circle.fill", action: clearSearch)
                    .buttonStyle(.plain).labelStyle(.iconOnly).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(.primary.opacity(0.055), in: Capsule())
        .overlay(Capsule().strokeBorder(searchFocused ? Color.accentColor : .clear, lineWidth: 2))
        .padding(.horizontal, 12).padding(.bottom, 14)
        .help("Search Sidebar (⌘F)")
    }

    private var identity: some View {
        Button {
            showAppInfo.toggle()
        } label: {
            HStack(spacing: 10) {
                AppMark(size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Shax").font(.system(size: 16, weight: .semibold))
                    if !model.empty {
                        HStack(spacing: 5) {
                            if model.connected {
                                Circle().fill(.green).frame(width: 6, height: 6)
                            }
                            Text(model.sharing ? "Gateway" : model.prefs.mode.rawValue)
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("About Shax")
        .popover(isPresented: $showAppInfo) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Shax").font(.headline)
                Text(
                    model.hasEngine
                        ? "Mihomo engine · Profiles encrypted on this Mac"
                        : "Install Mihomo or Clash Verge to add servers."
                )
                .fixedSize(horizontal: false, vertical: true)
                if let path = EngineLocation.binary {
                    Text(path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            .padding(20).frame(width: 266)
        }
    }
}

struct QuickControls: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var open
    @Environment(\.dismiss) private var dismiss
    @State private var confirmStop = false

    private func showApp() {
        dismiss()
        open(id: "main")
        NSApp.activate()
    }

    private var connection: Binding<Bool> {
        Binding(get: { model.connected }, set: { on in
            if !on && model.sharing { confirmStop = true }
            else { model.setConnected(on) }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                AppMark(size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Shax").font(.headline)
                    if !model.empty {
                        Text(model.operation ?? (model.connected ? model.prefs.mode.rawValue : "Disconnected"))
                            .foregroundStyle(.secondary).font(.callout)
                    }
                }
                Spacer()
                if !model.empty {
                    Toggle("Connection", isOn: connection)
                        .toggleStyle(.switch).labelsHidden()
                        .disabled(model.selected == nil || model.busy || model.panel != nil || !model.hasEngine)
                }
            }
            if !model.empty {
                Divider()
                Picker("Server", selection: Binding(get: { model.prefs.preferredID }, set: { model.pick($0) })) {
                    Text("Automatic").tag(Server.ID?.none)
                    ForEach(model.servers) { server in
                        Text("\(server.city) · \(server.transport)").tag(Optional(server.id))
                    }
                }
                .disabled(model.busy || model.panel != nil)
                if model.connected && model.prefs.mode == .local {
                    LabeledContent("HTTP & SOCKS5") { CopyAddress(address: model.localAddress) }
                        .font(.callout)
                }
            }
            if let problem = model.problem { Text(problem).font(.caption).foregroundStyle(.secondary) }
            if model.sharing {
                Label(
                    model.connectedCount == 1
                        ? "1 device allowed" : "\(model.connectedCount) devices allowed",
                    systemImage: "wifi.router"
                )
                .foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                if model.empty {
                    Button("Set Up Shax…") {
                        model.page = .connection
                        showApp()
                    }.buttonStyle(.glassProminent)
                } else {
                    Button("Open Shax", action: showApp)
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(17).frame(width: 300)
        .confirmStopSharing(model, when: $confirmStop)
    }
}
