import Foundation
import Observation
import ShaxKit

@MainActor @Observable
final class AppModel {
    private var history: [Page] = [.connection]
    private var position = 0
    var canGoBack: Bool { position > 0 }
    var canGoForward: Bool { position + 1 < history.count }
    var page: Page? {
        get { history[position] }
        set {
            guard let next = newValue, next != history[position] else { return }
            browsingCode = nil
            gatewayStep = .access
            history.removeSubrange((position + 1)...)
            history.append(next)
            position += 1
        }
    }
    func back() {
        if gatewayStep != .access {
            gatewayStep = .access
        } else if browsingCode != nil {
            browsingCode = nil
        } else {
            goBack()
        }
    }
    func goBack() {
        if canGoBack {
            browsingCode = nil
            gatewayStep = .access
            position -= 1
        }
    }
    func goForward() {
        if canGoForward {
            browsingCode = nil
            gatewayStep = .access
            position += 1
        }
    }

    let menuOptions = MenuBarOptions()
    var browsingCode: String?
    enum GatewayStep { case access, devices, review }
    var gatewayStep: GatewayStep = .access
    var trafficExpanded = true {
        didSet { layout?.set(!trafficExpanded, forKey: "hideTrafficGraph") }
    }
    /// Remember display choices in the real app only. Demo, export and tests start from the defaults.
    private var layout: UserDefaults?
    var panel: Panel?
    var helperEnabled = false
    var problem: String?
    var operation: String?
    var busy: Bool { operation != nil }
    var locked: Bool { busy || connected }
    private let installedEngine = EngineLocation.binary != nil
    private(set) var isDemo = false
    #if DEBUG
        /// How long the demo app pretends to connect. Tests connect at once.
        private var demoDelay: Duration?
    #endif
    var hasEngine: Bool { isDemo || installedEngine }
    private let vault: Vault?
    private var storageReadFailed = false
    private(set) var core: Core?
    private var network: NetworkSession?
    private var monitor: Task<Void, Never>?
    /// The connection attempt in progress. Nil once it finishes or is cancelled.
    private var attempt: Task<Void, Never>?
    private var maintenance: Task<Void, Never>?
    private var retryAfter = Date.distantPast

    var prefs: Preferences {
        didSet {
            guard !storageReadFailed, let vault else { return }
            do { try vault.write(prefs) } catch {
                problem =
                    "Span couldn’t save the update. Your last saved profiles are unchanged. Check Keychain access and disk space."
            }
        }
    }
    private(set) var started: Date?
    /// A connection that ended by itself. It stays until the person reconnects or dismisses it.
    private(set) var loss: Loss?
    struct Loss: Equatable { let reason: String, sharing: Bool }
    /// Set by the running app. Demo, export and tests never post notifications.
    @ObservationIgnored var notifyLoss: (String) -> Void = { _ in }
    @ObservationIgnored var didConnect: () -> Void = {}
    private(set) var sharing = false
    private(set) var link: Link?
    private(set) var rates = [Rates]()
    private(set) var activeServerID: String?
    /// Subscriptions whose last refresh failed. Their previous servers stay available.
    private(set) var refreshFailures = Set<UUID>()
    /// Gateway always runs over TUN and leaves the saved mode alone.
    var mode: Mode { sharing ? .tun : prefs.mode }
    var connected: Bool { started != nil }
    var connecting: Bool { attempt != nil }
    var linkState: LinkState {
        if connecting { return .connecting }
        if loss != nil { return .lost }
        return connected ? .connected : .disconnected
    }
    var selected: Server? {
        if let activeServerID { return servers.first { $0.id == activeServerID } }
        return prefs.selected
    }
    var selectedFeed: Subscription? {
        guard let id = selected?.id else { return nil }
        return prefs.feeds.first { id.hasPrefix($0.prefix) }
    }
    var servers: [Server] { prefs.servers }
    var otherServers: [Server] { prefs.otherServers(current: selected) }
    func quickTitle(for server: Server) -> String {
        let name = prefs.feeds.first { server.id.hasPrefix($0.prefix) }?.name
        return [server.city, name, server.transport].compactMap { $0 }.joined(separator: " · ")
    }
    var canToggleConnection: Bool {
        panel == nil && (connecting || (!busy && (connected || (hasEngine && selected != nil))))
    }
    var toggleTitle: String {
        if connecting { return "Cancel" }
        if loss != nil { return "Reconnect" }
        return sharing ? "Stop Sharing…" : connected ? "Disconnect" : "Connect"
    }
    /// Cancel, reconnect, disconnect or connect, matching `toggleTitle`.
    func toggleConnection() {
        if connecting {
            cancelConnecting()
        } else if let loss {
            setConnected(true, share: loss.sharing)
        } else {
            setConnected(!connected)
        }
    }
    var canRefresh: Bool { !isDemo && !locked && hasEngine && prefs.feeds.contains { $0.url != nil } }
    var searchesServers: Bool { page == .servers && !empty }
    var empty: Bool { prefs.feeds.isEmpty }
    var address: String { link?.address ?? "Unavailable" }
    var allowAllDevices: Bool {
        get { prefs.allDevicesNetwork == link && link?.privateLAN == true }
        set {
            guard !locked, let link, link.privateLAN else { return }
            prefs.allDevicesNetwork = newValue ? link : nil
        }
    }
    var clients: [String] {
        guard !allowAllDevices, let link, prefs.deviceNetwork == link else { return [] }
        return prefs.devices.filter { $0.allowed && link.accepts($0.id) }.map(\.id)
    }
    var gatewayAccess: GatewayAccess {
        if allowAllDevices { return .allDevices }
        let addresses = clients
        return addresses.isEmpty ? .off : .selected(addresses)
    }
    var connectedCount: Int { sharing ? clients.count : 0 }
    var gatewayStatus: String {
        if allowAllDevices { return "All devices on this network" }
        let count = connectedCount
        return count == 1 ? "1 device allowed" : "\(count) devices allowed"
    }
    var status: String {
        if let operation { return operation }
        if !hasEngine { return "Engine unavailable" }
        if !connected { return "Not Connected" }
        return mode == .local ? "Listening on 127.0.0.1:\(prefs.port)" : "Connected"
    }
    var localAddress: String { "127.0.0.1:\(prefs.port)" }

    init(vault: Vault? = nil, settings: Preferences = Preferences()) {
        self.vault = vault
        #if DEBUG
            if IllustrationExport.isRunning {
                self.prefs = settings
                link = IllustrationExport.exampleNetwork
                return
            }
        #endif
        // Initialize once so opening the vault never triggers the autosave observer.
        do {
            self.prefs = try vault?.read() ?? settings
        } catch {
            self.prefs = settings
            storageReadFailed = true
            problem =
                "Couldn’t open saved profiles. Unlock your login keychain and reopen Span. The saved file will not be overwritten."
        }
        link = Link.current()
    }

    static func live() -> AppModel {
        #if DEBUG
            if Bundle.main.bundleIdentifier == "local.shax.demo" { return demo(delay: .seconds(2)) }
            if IllustrationExport.isRunning { return AppModel() }
        #endif
        let model = AppModel(vault: Vault())
        model.helperEnabled = NetworkHelper.enabled
        model.restoreLayout(from: .standard)
        model.didConnect = LossNotice.prepare
        model.notifyLoss = LossNotice.post
        model.maintenance = Task { [weak model] in
            while !Task.isCancelled, let model {
                model.checkRefresh()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        return model
    }

    func restoreLayout(from defaults: UserDefaults) {
        trafficExpanded = !defaults.bool(forKey: "hideTrafficGraph")
        layout = defaults
    }

    #if DEBUG
        /// Isolated UI playground. No vault, background refresh, listener or privileged helper.
        static func demo(delay: Duration? = nil) -> AppModel {
            let model = AppModel(settings: IllustrationExport.exampleProfiles)
            model.isDemo = true
            model.demoDelay = delay
            model.link = IllustrationExport.exampleNetwork
            model.startDemo(sharing: false, initial: true)
            return model
        }

        private func startDemo(sharing: Bool, initial: Bool = false) {
            guard let server = selected else { return }
            self.sharing = sharing
            started = .now.addingTimeInterval(initial ? -5022 : 0)
            prefs.rememberServer(server.id)
            let samples = IllustrationExport.exampleTraffic
            rates = initial ? samples : []
            monitor = Task { [weak self] in
                var index = 0
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard let self, !Task.isCancelled else { return }
                    self.rates.append(samples[index])
                    if self.rates.count > 60 { self.rates.removeFirst() }
                    index = (index + 1) % samples.count
                }
            }
        }

        func loseDemoConnection() {
            if isDemo { lose(Problem("This is a simulated interruption.")) }
        }

        func showExampleLoss(_ reason: String?) {
            guard IllustrationExport.isRunning else { return }
            loss = reason.map { Loss(reason: $0, sharing: false) }
        }

        func showExampleSession(_ samples: [Rates]) {
            guard IllustrationExport.isRunning else { return }
            started = samples.isEmpty ? nil : .now.addingTimeInterval(-5022)
            rates = samples
        }
    #endif

    func readNetwork() {
        if isDemo { return }
        #if DEBUG
            if IllustrationExport.isRunning { return }
        #endif
        if !locked { link = Link.current() }
    }
    func matches(_ page: Page, search: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty || page.rawValue.localizedCaseInsensitiveContains(query) { return true }
        let keywords: [String] =
            switch page {
            case .connection:
                [
                    "System Proxy", "Local Proxy", "TUN", "SOCKS5", "Port", "Mode", "Routing", "Network", "Latency",
                    "Traffic", "Activity", "Protocol", "VPN", "Network Helper",
                ]
            case .settings: ["Settings", "Speeds"]
            case .servers: ["Servers", "Test Latency"] + servers.flatMap { [$0.city, $0.transport] }
            case .subscriptions: ["Refresh", "Link", "Import", "Rename"] + prefs.feeds.flatMap { [$0.name, $0.host] }
            case .gateway:
                ["Router", "DNS", "Sharing", "Wi-Fi", "Allow All Devices", "IP Address", address]
                    + prefs.devices.map(\.name)
            case .rules: ["Domain", "Block", "Direct", "Routing"] + prefs.rules.map(\.domain)
            }
        return keywords.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    func add(_ input: Subscription) async throws {
        let feed = try await prepare(input)
        try savePrepared(feed)
    }

    /// Read the subscription once, then show a local preview before writing it to the vault.
    func prepare(_ input: Subscription) async throws -> Subscription {
        guard !isDemo else { throw Problem("Open Span to import a real subscription.") }
        guard !locked, !storageReadFailed else { throw Problem("Disconnect first and check Keychain access.") }
        operation = "Importing…"
        defer { operation = nil }
        var feed = input
        if let url = feed.url {
            guard !prefs.feeds.contains(where: { $0.url == url }) else {
                throw Problem("This subscription has already been added.")
            }
            feed.payload = try await Importer.download(url)
        }
        feed = try await Importer.parse(feed)
        try Task.checkCancellation()
        return feed
    }

    func savePrepared(_ feed: Subscription) throws {
        guard !isDemo, !locked, !storageReadFailed, !feed.servers.isEmpty else {
            throw Problem("Disconnect first and check Keychain access.")
        }
        guard !prefs.feeds.contains(where: { $0.id == feed.id || (feed.url != nil && $0.url == feed.url) }) else {
            throw Problem("This subscription has already been added.")
        }
        var update = prefs
        if update.feeds.isEmpty { update.preferredID = feed.servers.first?.id }
        update.feeds.append(feed)
        prefs = update
        browse()
    }

    func renameSubscription(_ id: UUID, to input: String, refresh: Refresh? = nil) {
        guard !busy, !storageReadFailed, let index = prefs.feeds.firstIndex(where: { $0.id == id }) else { return }
        let current = prefs.feeds[index].name
        let name = Subscription.displayName(input, fallback: current)
        var feed = prefs.feeds[index]
        if let refresh, !locked, !isDemo, feed.url != nil { feed.refresh = refresh }
        guard name != current || feed.refresh != prefs.feeds[index].refresh else { return }
        // The engine uses the subscription UUID, so a display name can change during a session.
        feed.name = name
        prefs.feeds[index] = feed
    }

    func remove(_ id: UUID) {
        guard !locked else { return }
        prefs.remove(id)
        refreshFailures.remove(id)
    }
    private func checkRefresh() {
        guard !locked, panel == nil, Date() > retryAfter else { return }
        let due = prefs.feeds.filter { feed in
            guard feed.url != nil, let delay = feed.refresh.interval else { return false }
            return Date().timeIntervalSince(feed.updated) >= delay
        }
        if !due.isEmpty { refresh(due, scheduled: true) }
    }

    /// A scheduled refresh reports failures in Subscriptions and never interrupts with an alert.
    func refresh(
        _ feeds: [Subscription], scheduled: Bool = false,
        download: @escaping @Sendable (URL) async throws -> Data = Importer.download
    ) {
        guard !isDemo, !locked else { return }
        operation = "Refreshing…"
        Task {
            defer { operation = nil }
            var failed = [String]()
            var reason = ""
            for id in feeds.map(\.id) {
                guard let i = prefs.feeds.firstIndex(where: { $0.id == id }), let url = prefs.feeds[i].url else {
                    continue
                }
                do {
                    var feed = prefs.feeds[i]
                    let measured = Dictionary(feed.servers.map { ($0.id, $0.latency) }) { first, _ in first }
                    feed.payload = try await download(url)
                    var valid = try await Importer.parse(feed)
                    for j in valid.servers.indices { valid.servers[j].latency = measured[valid.servers[j].id] ?? nil }
                    var update = prefs
                    update.feeds[i] = valid
                    update.pruneServerHistory()
                    if let id = update.preferredID, !update.servers.contains(where: { $0.id == id }) {
                        update.preferredID = valid.servers.first?.id
                    }
                    prefs = update
                    refreshFailures.remove(id)
                } catch {
                    refreshFailures.insert(id)
                    failed.append(prefs.feeds[i].name)
                    reason = (error as? Problem)?.message ?? ""
                }
            }
            if !failed.isEmpty {
                retryAfter = .now.addingTimeInterval(900)
                if !scheduled {
                    problem = [
                        "Couldn’t refresh \(failed.formatted()).", failed.count == 1 ? reason : "",
                        "Your previous servers are still available.",
                    ].filter { !$0.isEmpty }.joined(separator: " ")
                }
            }
        }
    }

    private func choose(_ id: String) {
        var update = prefs
        update.rememberServer(id)
        update.preferredID = id
        prefs = update
    }

    func pick(_ id: String) {
        guard !busy, servers.contains(where: { $0.id == id }) else { return }
        if let core {
            operation = "Switching…"
            Task {
                defer { operation = nil }
                do {
                    try await core.select(id)
                    activeServerID = id
                    choose(id)
                } catch { report(error) }
            }
        } else {
            choose(id)
        }
    }

    /// One click from the home screen: switch servers, or choose one and connect.
    func connect(to id: String) {
        guard !busy else { return }
        // Sharing resumes only if that is what was interrupted, as with Reconnect.
        let share = loss?.sharing ?? false
        pick(id)
        if !connected, canToggleConnection { setConnected(true, share: share) }
    }

    func testLatency() {
        guard !busy, !empty else { return }
        #if DEBUG
            if isDemo {
                let values = servers.map { ($0.id, max(1, ($0.latency ?? 30) + Int.random(in: -3...3))) }
                prefs.updateLatencies(Dictionary(uniqueKeysWithValues: values))
                return
            }
        #endif
        operation = "Testing…"
        let temporary = core == nil
        let engine = core ?? Core()
        Task {
            do {
                if temporary { _ = try await engine.launch(prefs) }
                let values = try await engine.latencies()
                prefs.updateLatencies(values)
            } catch { report(error) }
            if temporary { await engine.stop() }
            operation = nil
        }
    }

    func setConnected(_ on: Bool, share: Bool = false) {
        guard !busy, on != connected else { return }
        loss = nil
        if !on {
            operation = "Disconnecting…"
            Task { await disconnect() }
            return
        }
        guard !empty else {
            page = .subscriptions
            panel = .addSubscription
            return
        }
        let previousLink = link
        readNetwork()
        let access: GatewayAccess = share ? gatewayAccess : .off
        if share {
            guard link == previousLink else {
                problem = "The network changed. Review device access before sharing."
                return
            }
            guard access != .off else {
                problem = "Allow a device or turn on access for all devices on this network."
                return
            }
        }
        #if DEBUG
            if isDemo {
                guard let demoDelay else {
                    startDemo(sharing: share)
                    return
                }
                operation = "Connecting…"
                attempt = Task {
                    do {
                        try await Task.sleep(for: demoDelay)
                        attempt = nil
                        operation = nil
                        startDemo(sharing: share)
                    } catch { await Task { await disconnect() }.value }
                }
                return
            }
        #endif
        if share || prefs.mode != .local {
            helperEnabled = NetworkHelper.enabled
            guard helperEnabled else {
                panel = .networkHelper
                return
            }
        }
        operation = "Connecting…"
        attempt = Task { await connect(gateway: access) }
    }

    func cancelConnecting() {
        guard let attempt else { return }
        self.attempt = nil
        operation = "Disconnecting…"
        attempt.cancel()
    }

    func dismissLoss() { loss = nil }

    /// The engine or network session ended without being asked to.
    func lose(_ error: Error) {
        guard connected, loss == nil else { return }
        let reason = Self.message(for: error)
        loss = Loss(reason: reason, sharing: sharing)
        // Block other actions right away, before cleanup gets its turn.
        operation = "Disconnecting…"
        notifyLoss(reason)
        Task { await disconnect() }
    }

    private func connect(gateway: GatewayAccess) async {
        let engine = Core()
        core = engine
        let share = gateway != .off
        let mode: Mode = share ? .tun : prefs.mode
        do {
            if mode != .local, link?.physical != true {
                throw Problem("Connect to Wi-Fi or Ethernet and disconnect any other VPN first.")
            }
            _ = try await engine.launch(prefs, interface: mode == .tun ? link?.interface : nil)
            guard let chosen = prefs.selected else { throw Problem("Select a server.") }
            try await engine.select(chosen.id)
            try await engine.listen(port: prefs.port)
            try Task.checkCancellation()
            if mode != .local, let link {
                operation = "Starting network…"
                let request = NetworkRequest(
                    id: UUID(), appPID: getpid(), corePID: engine.lifetime.process.processIdentifier,
                    mode: mode, port: prefs.port, link: link, gateway: gateway)
                let service = try NetworkSession()
                network = service
                try await service.start(request)
            }
            let first = try await engine.totals()
            try Task.checkCancellation()
            attempt = nil
            started = .now
            sharing = share
            activeServerID = chosen.id
            prefs.rememberServer(chosen.id)
            rates = []
            operation = nil
            didConnect()
            monitor = Task { [weak self] in
                var last = first
                while !Task.isCancelled {
                    do {
                        try await Task.sleep(for: .seconds(1))
                        if let session = self?.network, !session.ready { throw session.failure() }
                        let latest = try await engine.totals()
                        try Task.checkCancellation()
                        self?.rates.append(latest.since(last))
                        if (self?.rates.count ?? 0) > 60 { self?.rates.removeFirst() }
                        last = latest
                    } catch {
                        if Task.isCancelled { return }
                        self?.lose(error)
                        return
                    }
                }
            }
        } catch {
            // Cleanup waits for the engine and helper to finish, so it can't inherit a cancelled task.
            if !Task.isCancelled { report(error) }
            await Task { await disconnect() }.value
        }
    }

    private func disconnect() async {
        attempt = nil
        operation = "Disconnecting…"
        monitor?.cancel()
        monitor = nil
        do { try await network?.stop() } catch { report(error) }
        network = nil
        await core?.stop()
        core = nil
        activeServerID = nil
        started = nil
        sharing = false
        rates = []
        operation = nil
    }
    func shutdown() {
        maintenance?.cancel()
        attempt?.cancel()
        monitor?.cancel()
        network?.release()
        core?.lifetime.end()
    }
    func report(_ error: Error) { problem = Self.message(for: error) }

    private static func message(for error: Error) -> String {
        (error as? Problem)?.message
            ?? "Span couldn’t complete this operation. Check the engine and your connection."
    }
}
