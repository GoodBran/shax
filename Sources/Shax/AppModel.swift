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
            history.removeSubrange((position + 1)...)
            history.append(next)
            position += 1
        }
    }
    func goBack() { if canGoBack { position -= 1 } }
    func goForward() { if canGoForward { position += 1 } }

    var header: ConnectionHeaderStyle = .overview {
        didSet { layout?.set(header.rawValue, forKey: "connectionHeader") }
    }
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
    var hasEngine: Bool { isDemo || installedEngine }
    private let vault: Vault?
    private var storageReadFailed = false
    private var core: Core?
    private var network: NetworkSession?
    private var monitor: Task<Void, Never>?
    private var maintenance: Task<Void, Never>?
    private var retryAfter = Date.distantPast

    var prefs: Preferences {
        didSet {
            guard !storageReadFailed, let vault else { return }
            do { try vault.write(prefs) } catch {
                problem =
                    "Shax couldn’t save the update. Your last saved profiles are unchanged. Check Keychain access and disk space."
            }
        }
    }
    private(set) var started: Date?
    private(set) var sharing = false
    private(set) var link: Link?
    private(set) var rates = [Rates]()
    private(set) var activeServerID: String?
    /// Subscriptions whose last refresh failed. Their previous servers stay available.
    private(set) var refreshFailures = Set<UUID>()
    /// Gateway always runs over TUN and leaves the saved mode alone.
    var mode: Mode { sharing ? .tun : prefs.mode }
    var connected: Bool { started != nil }
    var selected: Server? {
        if let activeServerID { return servers.first { $0.id == activeServerID } }
        return prefs.selected
    }
    var selectedFeed: Subscription? {
        guard let id = selected?.id else { return nil }
        return prefs.feeds.first { id.hasPrefix($0.prefix) }
    }
    var servers: [Server] { prefs.servers }
    var quickServers: [Server] { prefs.quickServers(current: selected?.id) }
    func quickTitle(for server: Server) -> String {
        let name = prefs.feeds.first { server.id.hasPrefix($0.prefix) }?.name
        return [server.city, name, server.transport].compactMap { $0 }.joined(separator: " · ")
    }
    var canToggleConnection: Bool {
        !busy && panel == nil && (connected || (hasEngine && selected != nil))
    }
    var toggleTitle: String { sharing ? "Stop Sharing…" : connected ? "Disconnect" : "Connect" }
    var canRefresh: Bool { !isDemo && !locked && hasEngine && prefs.feeds.contains { $0.url != nil } }
    var searchesServers: Bool { page == .servers && !empty }
    var empty: Bool { prefs.feeds.isEmpty }
    var address: String { link?.address ?? "Unavailable" }
    var clients: [String] {
        guard let link, prefs.deviceNetwork == link else { return [] }
        return prefs.devices.filter { $0.allowed && link.accepts($0.id) }.map(\.id)
    }
    var connectedCount: Int { sharing ? clients.count : 0 }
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
                "Couldn’t open saved profiles. Unlock your login keychain and reopen Shax. The saved file will not be overwritten."
        }
        link = Link.current()
    }

    static func live() -> AppModel {
        #if DEBUG
            if Bundle.main.bundleIdentifier == "local.shax.demo" { return demo() }
            if IllustrationExport.isRunning { return AppModel() }
        #endif
        let model = AppModel(vault: Vault())
        model.helperEnabled = NetworkHelper.enabled
        model.restoreLayout(from: .standard)
        model.maintenance = Task { [weak model] in
            while !Task.isCancelled, let model {
                model.checkRefresh()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        return model
    }

    func restoreLayout(from defaults: UserDefaults) {
        if let style = defaults.string(forKey: "connectionHeader").flatMap(ConnectionHeaderStyle.init) {
            header = style
        }
        trafficExpanded = !defaults.bool(forKey: "hideTrafficGraph")
        layout = defaults
    }

    #if DEBUG
        /// Isolated UI playground. No vault, background refresh, listener or privileged helper.
        static func demo() -> AppModel {
            let model = AppModel(settings: IllustrationExport.exampleProfiles)
            model.isDemo = true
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
        if !connected { link = Link.current() }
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
            case .servers: ["Test Latency"] + servers.flatMap { [$0.city, $0.transport] }
            case .subscriptions: ["Refresh", "Link", "Import", "Rename"] + prefs.feeds.flatMap { [$0.name, $0.host] }
            case .gateway:
                ["Router", "DNS", "Sharing", "Wi-Fi", "Devices", "IP Address", address] + prefs.devices.map(\.name)
            case .rules: ["Domain", "Block", "Direct", "Routing"] + prefs.rules.map(\.domain)
            }
        return keywords.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    func add(_ input: Subscription) async throws {
        guard !isDemo else { throw Problem("Open Shax to import a real subscription.") }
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
        var update = prefs
        if update.feeds.isEmpty { update.preferredID = feed.servers.first?.id }
        update.feeds.append(feed)
        prefs = update
        page = .servers
    }

    func renameSubscription(_ id: UUID, to input: String) {
        guard !busy, !storageReadFailed, let index = prefs.feeds.firstIndex(where: { $0.id == id }) else { return }
        let current = prefs.feeds[index].name
        let name = Subscription.displayName(input, fallback: current)
        guard name != current else { return }
        // The engine uses the subscription UUID, so a display name can change during a session.
        prefs.feeds[index].name = name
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
        update.preferredID = id
        update.rememberServer(id)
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
        if share {
            readNetwork()
            guard !clients.isEmpty else {
                problem = "Allow at least one device on the current network."
                return
            }
        }
        #if DEBUG
            if isDemo { startDemo(sharing: share); return }
        #endif
        if share || prefs.mode != .local {
            helperEnabled = NetworkHelper.enabled
            guard helperEnabled else {
                panel = .networkHelper
                return
            }
        }
        operation = "Connecting…"
        Task { await connect(share: share) }
    }

    private func connect(share: Bool) async {
        let engine = Core()
        core = engine
        let mode: Mode = share ? .tun : prefs.mode
        do {
            readNetwork()
            if mode != .local, link?.physical != true {
                throw Problem("Connect to Wi-Fi or Ethernet and disconnect any other VPN first.")
            }
            _ = try await engine.launch(prefs, interface: mode == .tun ? link?.interface : nil)
            guard let chosen = prefs.selected else { throw Problem("Select a server.") }
            try await engine.select(chosen.id)
            try await engine.listen(port: prefs.port)
            if mode != .local, let link {
                operation = "Starting network…"
                if share && clients.isEmpty { throw Problem("The allowed devices no longer match this network.") }
                let request = NetworkRequest(
                    id: UUID(), appPID: getpid(), corePID: engine.lifetime.process.processIdentifier,
                    mode: mode, port: prefs.port, link: link, clients: share ? clients : [])
                let service = try NetworkSession()
                network = service
                try await service.start(request)
            }
            let first = try await engine.totals()
            started = .now
            sharing = share
            activeServerID = chosen.id
            prefs.rememberServer(chosen.id)
            rates = []
            operation = nil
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
                        self?.report(error)
                        Task { await self?.disconnect() }
                        return
                    }
                }
            }
        } catch {
            report(error)
            await disconnect()
        }
    }

    private func disconnect() async {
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
        monitor?.cancel()
        network?.release()
        core?.lifetime.end()
    }
    func report(_ error: Error) {
        problem =
            (error as? Problem)?.message
            ?? "Shax couldn’t complete this operation. Check the engine and your connection."
    }
}
