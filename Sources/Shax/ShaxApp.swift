import ShaxKit
import SwiftUI

@main
struct SpanApp: App {
    @NSApplicationDelegateAdaptor(ShaxDelegate.self) private var delegate
    @Environment(\.openWindow) private var openWindow
    @State private var model = AppModel.live()
    @State private var searchRequest = 0

    var body: some Scene {
        delegate.prepareMenuBar(model: model, openWindow: openWindow)
        return scenes
    }

    @SceneBuilder private var scenes: some Scene {
        Window(Text(model.appName), id: "main") {
            MainView(model: model, searchRequest: searchRequest)
                .frame(minWidth: 694, minHeight: 552)
                .task {
                    #if DEBUG
                        if IllustrationExport.isRunning {
                            await IllustrationExport.run(model)
                        }
                    #endif
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .defaultSize(width: 694, height: 586)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { navigate(.settings) }.keyboardShortcut(",").disabled(model.panel != nil)
            }
            CommandGroup(after: .textEditing) {
                Button("Search Locations") {
                    navigate(.servers)
                    model.browsingCode = nil
                    searchRequest += 1
                }.keyboardShortcut("f").disabled(model.panel != nil)
            }
            CommandGroup(after: .sidebar) {
                Button("Quick Controls") { delegate.showQuickControls() }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .newItem) {
                Button("Add Subscription…") {
                    navigate(.subscriptions)
                    model.panel = .addSubscription
                }
                .keyboardShortcut("n")
                .disabled(model.isDemo || model.busy || model.panel != nil || !model.hasEngine)
            }
            CommandGroup(replacing: .help) {
                Link("Span Help", destination: URL(string: "https://span.goodbran.com/support/")!)
            }
            CommandMenu("Connection") {
                Button(model.toggleTitle) { delegate.toggleConnection() }
                    .keyboardShortcut("k")
                    .disabled(!model.canToggleConnection)
                if !model.isDemo {
                    Button("Network Helper…") {
                        openWindow(id: "main")
                        model.panel = .networkHelper
                    }
                    .disabled(model.busy || model.panel != nil)
                }
                Divider()
                Button("Test Latency") { model.testLatency() }
                    .keyboardShortcut("t")
                    .disabled(model.busy || model.empty || !model.hasEngine || model.panel != nil)
                Button("Refresh Subscriptions") { model.refresh(model.prefs.feeds) }
                    .keyboardShortcut("r")
                    .disabled(!model.canRefresh || model.panel != nil)
                #if DEBUG
                    if model.isDemo {
                        Divider()
                        Button("Simulate a Lost Connection") { model.loseDemoConnection() }
                            .disabled(model.linkState != .connected)
                    }
                #endif
            }
            CommandMenu("Navigate") {
                Button("Back") { model.back() }.keyboardShortcut("[")
                    .disabled(!model.canGoBack || model.panel != nil)
                Button("Forward") { model.goForward() }.keyboardShortcut("]")
                    .disabled(!model.canGoForward || model.panel != nil)
                Divider()
                ForEach(Array(Page.allCases.enumerated()), id: \.offset) { index, page in
                    Button(page.rawValue) { navigate(page) }.disabled(model.panel != nil)
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                }
            }
        }
    }

    private func navigate(_ page: Page) {
        openWindow(id: "main")
        model.page = page
    }
}

struct MainView: View {
    @Bindable var model: AppModel
    let searchRequest: Int
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Paint(scheme)
        let page = model.page ?? .connection
        ZStack {
            switch page {
            case .connection: arriving(ConnectionView(model: model))
            case .servers: arriving(ServersView(model: model, searchRequest: searchRequest))
            case .gateway: arriving(GatewayView(model: model))
            case .subscriptions, .rules, .settings: arriving(PreferencesView(model: model))
            }
        }
        // Settings changes its own tabs, below a title that stays put.
        .smoothly(Motion.page, [.subscriptions, .rules].contains(page) ? .settings : page)
        .font(.system(size: 14))
        .foregroundStyle(p.strong)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(p.background)
        .overlay(alignment: .topLeading) {
            if model.isDemo {
                Text("Demo").font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .foregroundStyle(p.muted).background(p.glass, in: Capsule())
                    .padding(.leading, model.page == .connection || model.page == .servers && !model.empty ? 96 : 134)
                    .padding(.top, 17)
                    .help("Simulated traffic and servers. Changes reset when you quit.")
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(RoomyTitleBar())
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !model.isDemo { model.helperEnabled = NetworkHelper.enabled }
        }
        .sheet(item: $model.panel) { panel in
            switch panel {
            case .networkHelper: NetworkHelperSheet(model: model)
            case .addSubscription: AddSubscription(model: model)
            case .importProfile(let url): AddSubscription(model: model, file: url)
            case .renameSubscription(let id):
                if let feed = model.prefs.feeds.first(where: { $0.id == id }) {
                    SubscriptionEditor(model: model, feed: feed)
                }
            case .server(let id):
                if let server = model.servers.first(where: { $0.id == id }), let feed = model.prefs.feed(of: id) {
                    ServerDetails(model: model, server: server, feed: feed)
                }
            case .region(let id):
                if let server = model.servers.first(where: { $0.id == id }) {
                    VStack(alignment: .leading, spacing: 18) {
                        RegionPicker(model: model, server: server) { model.panel = nil }
                        HStack {
                            Spacer()
                            Action(name: "Cancel") { model.panel = nil }.keyboardShortcut(.cancelAction)
                        }
                    }.spanSheet()
                }
            case .addDevice: AddDevice(model: model)
            case .deviceSetup: SetupGuide(model: model)
            case .editRule(let id):
                if let rule = model.prefs.rules.first(where: { $0.id == id }) {
                    AddRule(model: model, rule: rule)
                }
            case .addRule: AddRule(model: model)
            case .addRuleList: AddRuleList(model: model)
            case .editRuleList(let id):
                if let list = model.prefs.ruleLists?.first(where: { $0.id == id }) {
                    EditRuleList(model: model, list: list)
                }
            case .details: ConnectionDetails(model: model)
            }
        }
        .alert(
            model.appName,
            isPresented: Binding(
                get: { model.problem != nil && model.panel == nil },
                set: { if !$0 { model.problem = nil } })
        ) {
            Button("OK") { model.problem = nil }
        } message: {
            Text(model.problem ?? "")
        }
    }

    private func arriving(_ page: some View) -> some View {
        page.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(WindowHandle().accessibilityHidden(true)).background(Paint(scheme).background)
            .zIndex(Double(model.visits)).transition(.cover)
    }
}

/// An empty toolbar moves the window buttons in from the corner, level with Span's own.
private struct RoomyTitleBar: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.toolbar == nil else { return }
            let toolbar = NSToolbar(identifier: "main")
            toolbar.allowsUserCustomization = false
            window.toolbar = toolbar
            window.toolbarStyle = .unified
            window.titlebarSeparatorStyle = .none
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
}

struct TitleBar: View {
    let model: AppModel
    let title: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Paint(scheme)
        ZStack {
            HStack {
                SymbolButton(symbol: "chevron.left", label: "Back", size: 14, background: p.wash, action: model.back)
                Spacer()
                SymbolButton(symbol: "xmark", label: "Return to connection", size: 13, background: p.wash) {
                    model.page = .connection
                }
            }.padding(.leading, 96).padding(.trailing, 19)
            Text(title).font(.system(size: 15, weight: .semibold)).allowsHitTesting(false)
        }.frame(height: TitleStrip.height).background(TitleStrip())
    }
}

/// Moves the window like a title bar. Span draws its own content there, and some of it is a button.
struct TitleStrip: View {
    static let height: CGFloat = 55
    var body: some View { WindowHandle().frame(height: Self.height).accessibilityHidden(true) }
}

struct WindowHandle: NSViewRepresentable {
    /// For a handle over a button: a press that doesn't move still counts as a click.
    var click: (() -> Void)?

    final class Handle: NSView {
        var click: (() -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { click == nil }
        private var pressed: NSEvent?
        override func mouseDragged(with event: NSEvent) {
            guard let start = pressed else { return }
            let (from, to) = (start.locationInWindow, event.locationInWindow)
            guard hypot(to.x - from.x, to.y - from.y) > 3 else { return }
            pressed = nil
            window?.performDrag(with: start)
        }
        override func mouseUp(with event: NSEvent) {
            guard pressed != nil else { return }
            pressed = nil
            click?()
        }
        override func mouseDown(with event: NSEvent) {
            guard click == nil else {
                pressed = event
                return
            }
            guard event.clickCount == 2 else {
                window?.performDrag(with: event)
                return
            }
            // What a double-click does is up to System Settings.
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "None": break
            case "Minimize": window?.performMiniaturize(nil)
            default: window?.performZoom(nil)
            }
        }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.click = click }
}
