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

    var header: ConnectionHeaderStyle = .overview
    var trafficExpanded = true
    var panel: Panel?
    var problem: String?
    var operation: String?
    var busy: Bool { operation != nil }
    var locked: Bool { busy || connected }
    let hasEngine = EngineLocation.binary != nil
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
        return prefs.mode == .local ? "Listening on 127.0.0.1:\(prefs.port)" : "Connected"
    }
    var localAddress: String { "127.0.0.1:\(prefs.port)" }

    init(vault: Vault? = nil, settings: Preferences = Preferences()) {
        self.vault = vault
        self.prefs = settings
        #if DEBUG
            if IllustrationExport.isRunning {
                link = IllustrationExport.exampleNetwork
                return
            }
        #endif
        link = Link.current()
        if let vault {
            do { self.prefs = try vault.read() } catch {
                storageReadFailed = true
                problem =
                    "Couldn’t open saved profiles. Unlock your login keychain and reopen Shax. The saved file will not be overwritten."
            }
        }
    }

    static func live() -> AppModel {
        #if DEBUG
            if IllustrationExport.isRunning { return AppModel() }
        #endif
        let model = AppModel(vault: Vault())
        model.maintenance = Task { [weak model] in
            while !Task.isCancelled, let model {
                model.checkRefresh()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        return model
    }

    #if DEBUG
        func showExampleSession(_ samples: [Rates]) {
            guard IllustrationExport.isRunning else { return }
            started = samples.isEmpty ? nil : .now.addingTimeInterval(-5022)
            rates = samples
        }
    #endif

    func readNetwork() {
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
                    "Traffic", "Activity", "Protocol", "VPN",
                ]
            case .servers:
                ["Automatic", "Choose Fastest Server", "Test Latency"]
                    + servers.flatMap { [$0.city, $0.transport] }
            case .subscriptions: ["Refresh", "Link", "Import"] + prefs.feeds.flatMap { [$0.name, $0.host] }
            case .gateway:
                ["Router", "DNS", "Sharing", "Wi-Fi", "Devices", "IP Address", address] + prefs.devices.map(\.name)
            case .rules: ["Domain", "Block", "Direct", "Routing"] + prefs.rules.map(\.domain)
            }
        return keywords.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    func add(_ input: Subscription) async throws {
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
        var update = prefs
        if update.feeds.isEmpty { update.preferredID = feed.servers.first?.id }
        update.feeds.append(feed)
        prefs = update
        page = .servers
    }

    func remove(_ id: UUID) {
        guard !locked else { return }
        prefs.remove(id)
    }
    private func checkRefresh() {
        guard !locked, panel == nil, Date() > retryAfter else { return }
        let due = prefs.feeds.filter { feed in
            guard feed.url != nil, let delay = feed.refresh.interval else { return false }
            return Date().timeIntervalSince(feed.updated) >= delay
        }
        if !due.isEmpty { refresh(due) }
    }

    func refresh(_ feeds: [Subscription]) {
        guard !locked else { return }
        operation = "Refreshing…"
        Task {
            defer { operation = nil }
            var failed = [String]()
            for old in feeds {
                guard let url = old.url, let i = prefs.feeds.firstIndex(where: { $0.id == old.id }) else {
                    continue
                }
                do {
                    var feed = old
                    feed.payload = try await Importer.download(url)
                    let valid = try await Importer.parse(feed)
                    var update = prefs
                    update.feeds[i] = valid
                    if let id = update.preferredID, !update.servers.contains(where: { $0.id == id }) {
                        update.preferredID = valid.servers.first?.id
                    }
                    prefs = update
                } catch { failed.append(old.name) }
            }
            if !failed.isEmpty {
                retryAfter = .now.addingTimeInterval(900)
                problem =
                    "Refresh failed for \(failed.joined(separator: ", ")). The last working profiles were kept."
            }
        }
    }

    func pick(_ id: String?) {
        guard !busy else { return }
        guard let id else {
            testLatency(automatic: true)
            return
        }
        guard servers.contains(where: { $0.id == id }) else { return }
        if let core {
            operation = "Switching…"
            Task {
                defer { operation = nil }
                do {
                    try await core.select(id)
                    activeServerID = id
                    prefs.preferredID = id
                } catch { report(error) }
            }
        } else {
            prefs.preferredID = id
        }
    }

    func testLatency(automatic: Bool = false) {
        guard !busy, !empty else { return }
        operation = "Testing…"
        let temporary = core == nil
        let engine = core ?? Core()
        Task {
            do {
                if temporary { _ = try await engine.launch(prefs) }
                let values = try await engine.latencies()
                var update = prefs
                update.updateLatencies(values)
                if automatic || update.preferredID == nil {
                    if let fastest = update.servers.filter({ ($0.latency ?? 0) > 0 }).min(by: {
                        ($0.latency ?? .max) < ($1.latency ?? .max)
                    }) {
                        if !temporary {
                            try await engine.select(fastest.id)
                            activeServerID = fastest.id
                        }
                        update.preferredID = nil
                    } else {
                        problem =
                            "No server responded to the latency test. Check your connection or choose a server manually."
                    }
                }
                prefs = update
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
            prefs.mode = .tun
        }
        operation = "Connecting…"
        Task { await connect(share: share) }
    }

    private func connect(share: Bool) async {
        let engine = Core()
        core = engine
        do {
            readNetwork()
            if prefs.mode != .local, link?.physical != true {
                throw Problem("Connect to Wi-Fi or Ethernet and disconnect any other VPN first.")
            }
            _ = try await engine.launch(prefs, interface: prefs.mode == .tun ? link?.interface : nil)
            if prefs.preferredID == nil {
                operation = "Testing…"
                let result = try await engine.latencies()
                prefs.updateLatencies(result)
                guard (prefs.selected?.latency ?? 0) > 0 else {
                    throw Problem("No server responded. Choose a server manually or check the connection.")
                }
            }
            guard let chosen = prefs.selected else { throw Problem("Select a server.") }
            try await engine.select(chosen.id)
            try await engine.listen(port: prefs.port)
            if prefs.mode != .local, let link {
                operation = "Authorizing…"
                if share && clients.isEmpty { throw Problem("The allowed devices no longer match this network.") }
                let request = NetworkRequest(
                    id: UUID(), appPID: getpid(), corePID: engine.lifetime.process.processIdentifier,
                    mode: prefs.mode, port: prefs.port, link: link, clients: share ? clients : [])
                let service = NetworkSession(request)
                network = service
                try await service.start()
            }
            let first = try await engine.totals()
            started = .now
            sharing = share
            activeServerID = chosen.id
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
