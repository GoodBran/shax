import AppKit
import Observation
import ShaxKit

@MainActor @Observable
final class AppModel {
    private var history: [Page] = [.connection]
    private var position = 0 {
        didSet { visits += 1 }
    }
    /// Counts page changes, so the newest page can appear on top.
    private(set) var visits = 0
    var canGoBack: Bool { position > 0 }
    var canGoForward: Bool { position + 1 < history.count }
    var page: Page? {
        get { history[position] }
        set {
            guard let next = newValue, next != history[position] else { return }
            history.removeSubrange((position + 1)...)
            history.append(next)
            move(by: 1)
        }
    }
    private func move(by step: Int) {
        browsingCode = nil
        gatewayStep = .access
        // Settings keeps its place between tabs, and starts from the list when opened again.
        if ![.settings, .subscriptions, .rules].contains(history[position]) { openFeed = nil }
        position += step
    }
    func back() {
        if gatewayStep != .access {
            gatewayStep = .access
        } else if browsingCode != nil {
            browsingCode = nil
        } else if page == .subscriptions, openFeed != nil {
            openFeed = nil
        } else {
            goBack()
        }
    }
    func goBack() {
        if canGoBack { move(by: -1) }
    }
    func goForward() {
        if canGoForward { move(by: 1) }
    }

    let menuOptions = MenuBarOptions()
    var browsingCode: String?
    /// The subscription whose servers are on screen.
    var openFeed: UUID?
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
    private let installedEngine = EngineLocation.binary != nil
    private(set) var isDemo = false
    #if DEBUG
        /// How long the demo app pretends to connect. Tests connect at once.
        private var demoDelay: Duration?
    #endif
    var hasEngine: Bool { isDemo || installedEngine }
    /// This Mac's network and the helper that changes it. Tests bring their own.
    struct System {
        var link: () -> Link? = Link.current
        var helper: @MainActor () -> Bool = { NetworkHelper.enabled }
        var session: () throws -> NetworkSession = { try NetworkSession() }
        var signature: (Link) -> String? = { $0.signature }
        /// How long to keep trying before saying so. Nil, as in the demo, never tries on its own.
        var patience: Duration?
    }
    @ObservationIgnored var system = System()
    private let vault: Vault?
    private var storageReadFailed = false
    private(set) var core: Core?
    private var network: NetworkSession?
    private var monitor: Task<Void, Never>?
    /// The connection attempt in progress. Nil once it finishes or is cancelled.
    private var attempt: Task<Void, Never>?
    /// Works on bringing back a connection that ended by itself.
    private var recovery: Task<Void, Never>?
    private var tryNow = false
    private(set) var waitingForNetwork = false
    /// Still early enough to expect it back. After that `loss` says why it isn't.
    var recovering: Bool { recovery != nil && loss == nil }
    private var activity: NSObjectProtocol?
    private var asleep: Date?
    private var maintenance: Task<Void, Never>?
    private var retryAfter = Date.distantPast

    var prefs: Preferences {
        didSet {
            applySoon()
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
    /// How the running connection reaches this Mac, and which devices it lets in.
    private struct Plan: Equatable {
        var wholeMac: Bool, port: Int, access: GatewayAccess
        var sharing: Bool { access != .off }
    }
    private var running: Plan? {
        didSet { if running != oldValue { stayActive() } }
    }
    /// Moving from one plan to another, with the same server.
    private(set) var reconnecting = false
    var sharing: Bool { running?.sharing == true }
    private(set) var link: Link?
    private(set) var rates = [Rates]()
    private(set) var activeServerID: String?
    /// What the running engine was told, to notice edits.
    private var applied: Needs?
    /// Waits for a pause in the edits, then does the work in `updating`.
    private var applying: Task<Void, Never>?
    private var updating: Task<Void, Never>?
    private var edited = false
    /// Connection details by server name, read once for each version of a subscription.
    private var details = [UUID: (updated: Date, values: Task<[String: ServerValues], Never>)]()
    /// Subscriptions whose last refresh failed. Their previous servers stay available.
    private(set) var refreshFailures = Set<UUID>()
    private(set) var refreshingFeeds = Set<UUID>()
    /// The same for rule lists, and those being updated right now.
    private(set) var listFailures = Set<UUID>()
    private(set) var refreshingLists = Set<UUID>()
    /// Lists of a model that saves nothing, such as the demo.
    private var looseLists = [UUID: RuleSet]()
    private var indexes = [UUID: (updated: Date, index: Task<RuleIndex?, Never>)]()
    private var providerRules = [UUID: (updated: Date, rules: Task<ProviderRules, Never>)]()
    private var retryListsAfter = Date.distantPast
    /// Sharing always covers the whole Mac, and leaves the saved choice alone.
    var wholeMac: Bool { running?.wholeMac ?? prefs.wholeMac }
    var connected: Bool { started != nil }
    var connecting: Bool { attempt != nil }
    var linkState: LinkState {
        if connecting || reconnecting || recovering { return .connecting }
        if loss != nil { return .lost }
        return connected ? .connected : .disconnected
    }
    var selected: Server? {
        servers.first { $0.id == activeServerID } ?? prefs.selected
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
        panel == nil && (connecting || recovering || (!busy && (connected || (hasEngine && selected != nil))))
    }
    var toggleTitle: String {
        if connecting || recovering { return "Cancel" }
        if loss != nil { return "Reconnect" }
        return connected ? "Disconnect" : "Connect"
    }
    /// Cancel, reconnect, disconnect or connect, matching `toggleTitle`.
    func toggleConnection() {
        if connecting {
            cancelConnecting()
        } else if recovering {
            stopRecovering()
        } else if let loss {
            setConnected(true, share: loss.sharing)
        } else {
            setConnected(!connected)
        }
    }
    var canRefresh: Bool {
        !isDemo && !busy && hasEngine && refreshingFeeds.isEmpty && prefs.feeds.contains { $0.url != nil }
    }
    var searchesServers: Bool { page == .servers && !empty }
    var empty: Bool { prefs.feeds.isEmpty }
    var address: String { link?.address ?? "Unavailable" }
    var allowAllDevices: Bool {
        get { prefs.allDevicesNetwork == link && link?.privateLAN == true }
        set {
            guard !busy, let link, link.privateLAN else { return }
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
    /// Devices were added, removed or switched since sharing started. They wait for Update Sharing.
    var accessChanged: Bool { sharing && !Self.same(gatewayAccess, running?.access) }
    private static func same(_ a: GatewayAccess, _ b: GatewayAccess?) -> Bool {
        if case .selected(let a) = a, case .selected(let b)? = b { return Set(a) == Set(b) }
        return a == b
    }
    /// Whether the running session lets this address in.
    func isAllowed(_ address: String) -> Bool {
        switch running?.access {
        case .allDevices: true
        case .selected(let addresses): addresses.contains(address)
        case .off, nil: false
        }
    }
    var connectedCount: Int {
        if case .selected(let addresses)? = running?.access { addresses.count } else { 0 }
    }
    var gatewayStatus: String {
        if running?.access == .allDevices { return "All devices on this network" }
        let count = connectedCount
        return count == 1 ? "1 device allowed" : "\(count) devices allowed"
    }
    var localAddress: String { "127.0.0.1:\(prefs.port)" }

    init(vault: Vault? = nil, settings: Preferences = Preferences()) {
        self.vault = vault
        #if DEBUG
            if IllustrationExport.isRunning {
                self.prefs = Self.arranged(settings)
                link = IllustrationExport.exampleNetwork
                return
            }
        #endif
        // Initialize once so opening the vault never triggers the autosave observer.
        do {
            self.prefs = Self.arranged(try vault?.read() ?? settings)
        } catch {
            self.prefs = settings
            storageReadFailed = true
            problem =
                "Couldn’t open saved profiles. Unlock your login keychain and reopen Span. The saved file will not be overwritten."
        }
        link = Link.current()
    }

    /// An earlier version may have saved a provider's notes as servers.
    private static func arranged(_ saved: Preferences) -> Preferences {
        var prefs = saved
        for i in prefs.feeds.indices { prefs.feeds[i].arrange() }
        prefs.repairSelection()
        return prefs
    }

    static func live() -> AppModel {
        #if DEBUG
            if Bundle.main.bundleIdentifier == "local.shax.demo" { return demo(delay: .seconds(2)) }
            if IllustrationExport.isRunning { return AppModel() }
        #endif
        let model = AppModel(vault: Vault())
        model.helperEnabled = NetworkHelper.enabled
        model.restoreLayout(from: .standard)
        model.didConnect = {
            LossNotice.prepare()
            LoginItem.addOnce()
        }
        model.notifyLoss = LossNotice.post
        model.system.patience = .seconds(30)
        model.watchSleep()
        model.resume()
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
            running = Plan(wholeMac: sharing || prefs.wholeMac, port: prefs.port, access: sharing ? gatewayAccess : .off)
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

        private func reconnectDemo(to plan: Plan) {
            guard let demoDelay else { return running = plan }
            operation = "Reconnecting…"
            reconnecting = true
            Task {
                try? await Task.sleep(for: demoDelay)
                (running, reconnecting, operation) = (plan, false, nil)
            }
        }

        func loseDemoConnection() {
            if isDemo { lose(Problem("This is a simulated interruption.")) }
        }

        func showExampleRecovery(_ on: Bool, waiting: Bool = false) {
            recovery = on ? Task {} : nil
            waitingForNetwork = on && waiting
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

        /// A sharing session that only lets these addresses in.
        func showExampleSharing(_ allowed: [String]) {
            guard IllustrationExport.isRunning else { return }
            running = allowed.isEmpty ? nil : Plan(wholeMac: true, port: prefs.port, access: .selected(allowed))
        }
    #endif

    func readNetwork() {
        if isDemo { return }
        #if DEBUG
            if IllustrationExport.isRunning { return }
        #endif
        // The helper holds on to this network while it covers the whole Mac.
        if !busy, running?.wholeMac != true { link = system.link() }
    }
    func matches(_ page: Page, search: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty || page.rawValue.localizedCaseInsensitiveContains(query) { return true }
        let keywords: [String] =
            switch page {
            case .connection:
                [
                    "Whole Mac", "Local Proxy", "TUN", "SOCKS5", "Port", "Mode", "Routing", "Network", "Latency", "Traffic",
                    "Activity", "Protocol", "VPN", "Network Helper",
                ]
            case .settings: ["Settings", "Speeds"]
            case .servers: ["Servers", "Test Latency"] + servers.flatMap { [$0.city, $0.transport] }
            case .subscriptions: ["Refresh", "Link", "Import", "Rename"] + prefs.feeds.flatMap { [$0.name, $0.host] }
            case .gateway:
                ["Router", "DNS", "Sharing", "Wi-Fi", "Allow All Devices", "IP Address", address]
                    + prefs.devices.map(\.name)
            case .rules: ["Domain", "Block", "Direct", "Routing", "Rule Lists"] + prefs.rules.map(\.domain)
                + (prefs.ruleLists ?? []).map(\.name)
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
        guard !busy, !storageReadFailed else { throw Problem("Span is busy. Try again in a moment.") }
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
        guard !isDemo, !busy, !storageReadFailed, !feed.servers.isEmpty else {
            throw Problem("Span couldn’t save this subscription. Check Keychain access and try again.")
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
        if let refresh, !isDemo, feed.url != nil { feed.refresh = refresh }
        guard name != current || feed.refresh != prefs.feeds[index].refresh else { return }
        // The engine uses the subscription UUID, so a display name can change during a session.
        feed.name = name
        prefs.feeds[index] = feed
    }

    func remove(_ id: UUID) {
        guard !busy else { return }
        prefs.remove(id)
        refreshFailures.remove(id)
        details[id] = nil
        providerRules[id] = nil
        if openFeed == id { openFeed = nil }
    }

    var canEditServers: Bool { !busy && !storageReadFailed }

    func removeServer(_ id: String) {
        if canEditServers { prefs.setRemoved(id, true) }
    }
    func restoreServers(in feed: UUID) {
        if canEditServers { prefs.restoreServers(in: feed) }
    }
    func setNote(_ id: String, _ note: Bool) {
        if canEditServers { prefs.setNote(id, note) }
    }
    func save(_ edit: ServerEdit, region: String, for id: String) {
        guard canEditServers else { return }
        var update = prefs
        update.setEdit(edit, region: region, for: id)
        prefs = update
    }

    /// The provider's own connection details for each server in a subscription.
    func connectionDetails(of feed: Subscription) async -> [String: ServerValues] {
        if let known = details[feed.id], known.updated == feed.updated { return await known.values.value }
        let payload = feed.payload
        let task = Task.detached(priority: .userInitiated) { (try? Profile(payload).values) ?? [:] }
        details[feed.id] = (feed.updated, task)
        return await task.value
    }
    // MARK: Rule lists

    var canEditLists: Bool { !storageReadFailed && prefs.policy == .rules }
    /// Through Span itself while connected, so lists blocked on this network can still be read.
    private var listPort: Int? { connected && !isDemo ? prefs.port : nil }

    private func contents(_ list: RuleList) throws -> RuleSet {
        guard let vault else {
            guard let set = looseLists[list.id] else { throw Problem("This list is empty.") }
            return set
        }
        return try vault.readList(list.id)
    }
    private func store(_ set: RuleSet, _ id: UUID) throws {
        if let vault { try vault.writeList(set, id) } else { looseLists[id] = set }
    }

    /// Read a list once and describe it, before anything is saved.
    func prepareList(_ list: RuleList, file: URL? = nil) async throws -> (RuleList, RuleSet) {
        if let url = list.url, prefs.ruleLists?.contains(where: { $0.url == url }) == true {
            throw Problem("This list has already been added.")
        }
        guard !isDemo else { throw Problem("Open Span to import a real list.") }
        let port = listPort
        let set = try await Task.detached(priority: .userInitiated) {
            if let file { return try RuleSet(Importer.file(file, limit: RuleSet.limit)) }
            guard let url = list.url else { throw Problem("Enter an HTTPS link or choose a file.") }
            return try RuleSet(await Importer.list(url, through: port))
        }.value
        try Task.checkCancellation()
        var described = list
        described.describe(set)
        return (described, set)
    }
    func addList(_ list: RuleList, _ set: RuleSet) throws {
        guard canEditLists else { throw Problem("Span is busy. Try again in a moment.") }
        do { try store(set, list.id) } catch { throw Problem("Span couldn’t save this list. Check Keychain access and disk space.") }
        // IP ranges make the engine look up every name that gets that far, so names go first.
        var lists = prefs.ruleLists ?? []
        let place = list.unit == .ranges ? nil : lists.lastIndex { $0.unit != .ranges }.map { $0 + 1 } ?? 0
        lists.insert(list, at: place ?? lists.count)
        prefs.ruleLists = lists
    }
    func updateList(_ id: UUID, _ change: (inout RuleList) -> Void) {
        guard canEditLists, let i = prefs.ruleLists?.firstIndex(where: { $0.id == id }) else { return }
        var lists = prefs.ruleLists ?? []
        change(&lists[i])
        prefs.ruleLists = lists
    }
    func moveList(_ id: UUID, by step: Int) {
        var lists = prefs.ruleLists ?? []
        guard canEditLists, let i = lists.firstIndex(where: { $0.id == id }), lists.indices.contains(i + step) else { return }
        lists.swapAt(i, i + step)
        prefs.ruleLists = lists
    }
    func removeList(_ id: UUID) {
        guard canEditLists, let lists = prefs.ruleLists, lists.contains(where: { $0.id == id }) else { return }
        let rest = lists.filter { $0.id != id }
        prefs.ruleLists = rest.isEmpty ? nil : rest
        vault?.removeList(id)
        (looseLists[id], indexes[id]) = (nil, nil)
        listFailures.remove(id)
    }
    func useProviderRules(_ feed: UUID, _ on: Bool) {
        guard canEditLists else { return }
        var used = prefs.providerRules ?? []
        if on { used.insert(feed) } else { used.remove(feed) }
        prefs.providerRules = used.isEmpty ? nil : used
    }

    /// Downloads don't touch the connection, so they never hold it up.
    func refreshLists(
        _ ids: [UUID], scheduled: Bool = false,
        download: @escaping @Sendable (URL, Int?) async throws -> Data = Importer.list
    ) {
        guard !isDemo, !storageReadFailed else { return }
        let lists = (prefs.ruleLists ?? []).filter { ids.contains($0.id) && $0.url != nil && !refreshingLists.contains($0.id) }
        guard !lists.isEmpty else { return }
        refreshingLists.formUnion(lists.map(\.id))
        let port = listPort
        Task {
            var failed = [String]()
            var reason = ""
            for list in lists {
                defer { refreshingLists.remove(list.id) }
                guard let url = list.url else { continue }
                do {
                    let set = try await Task.detached { try RuleSet(await download(url, port)) }.value
                    // It may have been changed or removed in the meantime.
                    guard let i = prefs.ruleLists?.firstIndex(where: { $0.id == list.id }) else { continue }
                    try store(set, list.id)
                    prefs.ruleLists?[i].describe(set)
                    listFailures.remove(list.id)
                } catch {
                    guard prefs.ruleLists?.contains(where: { $0.id == list.id }) == true else { continue }
                    listFailures.insert(list.id)
                    failed.append(list.name)
                    reason = (error as? Problem)?.message ?? ""
                }
            }
            guard !failed.isEmpty else { return }
            retryListsAfter = .now.addingTimeInterval(900)
            if !scheduled {
                problem = "Couldn’t update \(failed.formatted()). \(reason) The earlier version is still in use."
            }
        }
    }

    /// The rules a subscription brings, read once for each version of it.
    func rules(from feed: Subscription) async -> ProviderRules {
        if let known = providerRules[feed.id], known.updated == feed.updated { return await known.rules.value }
        let payload = feed.payload
        let task = Task.detached(priority: .userInitiated) { ProviderRules(payload) }
        providerRules[feed.id] = (feed.updated, task)
        return await task.value
    }

    /// Everything the engine needs. A list that can't be read stops the connection, or its rules would quietly not apply.
    private func routing() async throws -> Routing {
        var routing = Routing()
        for list in prefs.activeLists {
            do { routing.lists[list.id] = try contents(list) } catch {
                throw Problem("Span couldn’t read the rule list “\(list.name)”. Refresh it, or turn it off.")
            }
        }
        for feed in prefs.activeProviders { routing.providers[feed.id] = await rules(from: feed) }
        return routing
    }

    private func index(_ list: RuleList) async -> RuleIndex? {
        if let known = indexes[list.id], known.updated == list.updated { return await known.index.value }
        let set = try? contents(list)
        let task = Task.detached(priority: .userInitiated) { set.map(RuleIndex.init) }
        indexes[list.id] = (list.updated, task)
        return await task.value
    }

    struct Route: Equatable {
        enum Source: Equatable { case rule(String), list(String), provider(String), fallback, all }
        let destination: Destination, source: Source
        /// An IP range could still decide, once the name is resolved.
        var maybeByAddress = false
    }
    /// Follows the same order as the engine, without contacting the site.
    func route(for name: String) async -> Route {
        if prefs.policy == .all { return Route(destination: .proxy, source: .all) }
        if let rule = prefs.matchingRule(for: name) { return Route(destination: rule.destination, source: .rule(rule.domain)) }
        var byAddress = false
        for list in prefs.activeLists {
            guard let index = await index(list) else { continue }
            if index.covers(name) {
                return Route(destination: list.destination, source: .list(list.name), maybeByAddress: byAddress)
            }
            byAddress = byAddress || index.hasRanges
        }
        for feed in prefs.activeProviders {
            let rules = await rules(from: feed)
            if let match = rules.match(name) {
                return Route(destination: match.destination, source: .provider(feed.name), maybeByAddress: byAddress)
            }
            byAddress = byAddress || rules.hasRanges
        }
        return Route(destination: prefs.fallback, source: .fallback, maybeByAddress: byAddress)
    }

    private func checkLists() {
        guard !busy, panel == nil, Date() > retryListsAfter else { return }
        let due = (prefs.ruleLists ?? []).filter { list in
            guard list.on, list.url != nil, let delay = list.refresh.interval else { return false }
            return Date().timeIntervalSince(list.updated) >= delay
        }
        if !due.isEmpty { refreshLists(due.map(\.id), scheduled: true) }
    }

    // MARK: Refreshing

    private func checkRefresh() {
        checkLists()
        guard !busy, refreshingFeeds.isEmpty, panel == nil, Date() > retryAfter else { return }
        let due = prefs.feeds.filter { feed in
            guard feed.url != nil, let delay = feed.refresh.interval else { return false }
            return Date().timeIntervalSince(feed.updated) >= delay
        }
        if !due.isEmpty { refresh(due, scheduled: true) }
    }

    /// Downloads don't touch the connection. The engine takes up the new servers once they're here.
    /// A scheduled refresh reports failures in Subscriptions and never interrupts with an alert.
    func refresh(
        _ feeds: [Subscription], scheduled: Bool = false,
        download: @escaping @Sendable (URL) async throws -> Data = Importer.download
    ) {
        guard !isDemo, !storageReadFailed else { return }
        let feeds = feeds.filter { $0.url != nil && !refreshingFeeds.contains($0.id) }
        guard !feeds.isEmpty else { return }
        refreshingFeeds.formUnion(feeds.map(\.id))
        Task {
            var failed = [String]()
            var reason = ""
            for feed in feeds {
                let id = feed.id
                defer { refreshingFeeds.remove(id) }
                guard var input = prefs.feeds.first(where: { $0.id == id }), let url = input.url else { continue }
                do {
                    input.payload = try await download(url)
                    let valid = try await Importer.parse(input)
                    // It may have been renamed, edited or removed in the meantime.
                    var update = prefs
                    guard let i = update.feeds.firstIndex(where: { $0.id == id }) else { continue }
                    update.feeds[i].take(valid)
                    update.pruneServerHistory()
                    update.repairSelection(from: i)
                    prefs = update
                    refreshFailures.remove(id)
                } catch {
                    guard let name = prefs.feeds.first(where: { $0.id == id })?.name else { continue }
                    refreshFailures.insert(id)
                    failed.append(name)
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

    // MARK: Edits while connected

    /// The parts of the settings that the engine works from.
    private struct Needs: Equatable {
        struct Feed: Equatable {
            let id: UUID, updated: Date, hidden: Set<String>, edits: [String: ServerValues]
        }
        let feeds: [Feed], rules: [String], lists: [RuleList]
        init(_ prefs: Preferences) {
            feeds = prefs.feeds.map {
                Feed(id: $0.id, updated: $0.updated, hidden: $0.hiddenNames, edits: $0.connectionEdits)
            }
            rules = prefs.coreRules + prefs.activeProviders.map(\.id.uuidString)
            lists = prefs.activeLists
        }
    }

    /// Keep the engine in step with every edit. Quick edits are taken together.
    private func applySoon() {
        guard core != nil else { return }
        edited = true
        guard applying == nil else { return }
        applying = Task {
            defer { applying = nil }
            while edited, core != nil {
                try? await Task.sleep(for: .milliseconds(120))
                while busy || updating != nil { try? await Task.sleep(for: .milliseconds(40)) }
                edited = false
                await catchUp()
            }
        }
    }

    /// Bring the engine up to date now. Anything that uses it does this first, so the two never overlap.
    private func catchUp() async {
        if let updating { await updating.value }
        guard connected, let core else { return }
        let needs = Needs(prefs)
        guard needs != applied else { return }
        guard let server = selected else {
            // The last server is gone, so there is nothing left to be connected to.
            if !busy { setConnected(false) }
            return
        }
        let work = Task {
            // Cleared here, so whoever waits for it never finds it finished but still in place.
            defer { updating = nil }
            do {
                try await update(core, wholeMac: running?.wholeMac == true, server: server)
            } catch {
                guard self.core === core else { return }
                applied = needs
                problem = "Your change is saved, but this connection still uses the earlier version. \(Self.message(for: error))"
            }
        }
        updating = work
        await work.value
    }

    private func update(_ engine: Core, wholeMac: Bool, server: Server) async throws {
        let needs = Needs(prefs)
        try await engine.update(
            prefs, interface: wholeMac ? link?.interface : nil, routing: try await routing(), server: server.id)
        guard core === engine else { return }
        applied = needs
        if activeServerID != server.id {
            activeServerID = server.id
            prefs.rememberServer(server.id)
        }
    }

    // MARK: Connecting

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
                await catchUp()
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
        guard !busy, !servers.isEmpty else { return }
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
                await catchUp()
                // Servers that arrive during the test weren't part of it.
                let tested = Set(servers.map(\.id))
                if temporary { _ = try await engine.launch(prefs) }
                let values = try await engine.latencies()
                prefs.updateLatencies(values, tested: tested)
            } catch { report(error) }
            if temporary { await engine.stop() }
            operation = nil
        }
    }

    func setConnected(_ on: Bool, share: Bool = false) {
        guard !busy, on != connected else { return }
        if on, recovery != nil { return retry() }
        loss = nil
        if !on {
            prefs.resume = nil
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
        guard !(share || prefs.wholeMac) || helperReady() else { return }
        operation = "Connecting…"
        attempt = Task { await connect(gateway: access) }
    }

    /// Covering the whole Mac needs the helper. Without it, offer to set it up.
    private func helperReady() -> Bool {
        if isDemo { return true }
        helperEnabled = system.helper()
        if !helperEnabled { panel = .networkHelper }
        return helperEnabled
    }

    func cancelConnecting() {
        guard let attempt else { return }
        self.attempt = nil
        operation = "Disconnecting…"
        attempt.cancel()
    }

    func dismissLoss() { stopRecovering() }

    /// The engine or network session ended without being asked to.
    func lose(_ error: Error, sharing: Bool? = nil) {
        guard connected, loss == nil else { return }
        if system.patience != nil, prefs.resume != nil {
            return recover(after: error, sharing: sharing ?? self.sharing)
        }
        let reason = Self.message(for: error)
        loss = Loss(reason: reason, sharing: sharing ?? self.sharing)
        // Block other actions right away, before cleanup gets its turn.
        operation = "Disconnecting…"
        notifyLoss(reason)
        Task { await disconnect() }
    }

    // MARK: Staying connected

    /// Try again until it works, someone stops it, or there is nothing to connect to.
    /// Sharing only comes back on the same network, for devices that were already let in.
    private func recover(after error: Error, sharing: Bool) {
        guard let patience = system.patience else { return }
        recovery?.cancel()
        (tryNow, loss) = (false, nil)
        if connected { operation = "Reconnecting…" }
        recovery = Task {
            if connected || core != nil { await Task { await disconnect(quietly: true) }.value }
            // Time asleep doesn't count.
            let clock = SuspendingClock()
            var reason = Self.message(for: error)
            var began = clock.now, next = clock.now
            var pause = Duration.seconds(1)
            var tried: Link?, seen: Link?
            var arrived = clock.now
            var told = false
            while !Task.isCancelled {
                if tryNow { (tryNow, began, next, pause) = (false, clock.now, clock.now, .seconds(1)) }
                let network = system.link()
                let needsNetwork = prefs.wholeMac || (prefs.resume?.access ?? .off) != .off
                waitingForNetwork = needsNetwork && network == nil
                // Without a network nothing goes around Span, so there is nothing to report yet.
                if waitingForNetwork { began = clock.now }
                if network != seen { (seen, arrived) = (network, clock.now) }
                // The router answers a moment after the address arrives, and sharing depends on knowing it.
                let settling = network != nil && network == prefs.resume?.link && prefs.resume?.signature != nil
                    && network.flatMap(system.signature) == nil && clock.now - arrived < .seconds(8)
                if !busy, !waitingForNetwork, !settling, clock.now >= next || network != tried {
                    (tried, link) = (network, network)
                    operation = "Reconnecting…"
                    do {
                        try await open(resumedAccess, quietly: true)
                        (recovery, loss, waitingForNetwork) = (nil, nil, false)
                        return
                    } catch {
                        reason = Self.message(for: error)
                        await Task { await disconnect(quietly: true) }.value
                    }
                    (next, pause) = (clock.now + pause, min(pause * 2, .seconds(30)))
                }
                if Task.isCancelled { return }
                if loss == nil, clock.now - began > patience {
                    loss = Loss(reason: reason, sharing: sharing)
                    if !told { notifyLoss(reason) }
                    told = true
                }
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
    }

    /// Bring back what was on when Span last quit, however that happened.
    func resume() {
        guard prefs.resume != nil, selected != nil, hasEngine, !connected else { return }
        recover(after: Problem("Span is still starting."), sharing: false)
    }

    /// Someone wants it back now, or the Mac just woke up.
    private func retry() { (tryNow, loss) = (true, nil) }

    private func stopRecovering() {
        prefs.resume = nil
        loss = nil
        guard let recovery else { return }
        recovery.cancel()
        self.recovery = nil
        waitingForNetwork = false
        if core != nil { operation = "Disconnecting…" }
    }

    /// Edits that waited for Update Sharing can take access away here, and never add any.
    var resumedAccess: GatewayAccess {
        guard let resume = prefs.resume, resume.access != .off, let link, link == resume.link,
            let signature = resume.signature, signature == system.signature(link)
        else { return .off }
        let addresses: [String]
        switch resume.access {
        case .off: return .off
        case .allDevices:
            if allowAllDevices { return .allDevices }
            addresses = clients
        case .selected(let earlier):
            addresses = earlier.filter { id in prefs.devices.contains { $0.id == id && $0.allowed } && link.accepts(id) }
        }
        return addresses.isEmpty ? .off : .selected(addresses)
    }

    private func remember(_ plan: Plan) {
        let shared = plan.sharing ? link : nil
        // On another network this Mac connects by itself, and sharing waits for the network it belongs to.
        if !plan.sharing, prefs.resume?.access ?? .off != .off { return }
        prefs.resume = Resume(access: plan.access, link: shared, signature: shared.flatMap(system.signature))
    }

    private func watchSleep() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.asleep = .now }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.wake() }
        }
    }
    private func wake() {
        let slept = asleep.map { Date.now.timeIntervalSince($0) } ?? 0
        asleep = nil
        if recovery != nil { return retry() }
        if slept > 60, connected, let core { Task { try? await core.dropConnections() } }
    }

    /// Keep macOS from pausing Span while connected, and this Mac from dozing off while others depend on it.
    private func stayActive() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        guard let running, !isDemo else { return }
        activity = ProcessInfo.processInfo.beginActivity(
            options: running.sharing ? .userInitiated : .userInitiatedAllowingIdleSystemSleep,
            reason: running.sharing ? "Sharing the connection with other devices" : "Keeping the connection up")
    }

    private func connect(gateway: GatewayAccess) async {
        do { try await open(gateway) } catch {
            // Cleanup waits for the engine and helper to finish, so it can't inherit a cancelled task.
            if !Task.isCancelled { report(error) }
            await Task { await disconnect() }.value
        }
    }

    private func open(_ gateway: GatewayAccess, quietly: Bool = false) async throws {
        let engine = Core()
        core = engine
        let plan = Plan(wholeMac: gateway != .off || prefs.wholeMac, port: prefs.port, access: gateway)
        if quietly, plan.wholeMac, !system.helper() {
            throw Problem("Network Helper is off. Turn it on in Settings, under Connection.")
        }
        if plan.wholeMac, link?.physical != true { throw Self.noNetwork }
        guard let chosen = prefs.selected else { throw Problem("Select a server.") }
        let needs = Needs(prefs)
        _ = try await engine.launch(
            prefs, interface: plan.wholeMac ? link?.interface : nil, routing: try await routing())
        try await engine.select(chosen.id)
        try await engine.listen(port: plan.port)
        try Task.checkCancellation()
        if plan.wholeMac {
            operation = "Starting network…"
            try await startNetwork(plan, engine)
        }
        let first = try await engine.totals()
        try Task.checkCancellation()
        attempt = nil
        started = .now
        running = plan
        remember(plan)
        activeServerID = chosen.id
        applied = needs
        prefs.rememberServer(chosen.id)
        rates = []
        operation = nil
        didConnect()
        monitor = Task { [weak self] in
            var last = first
            var misses = 0
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(1))
                    if let self, !reconnecting, let session = network, !session.ready { throw session.failure() }
                    misses += 1
                    let latest = try await engine.totals()
                    try Task.checkCancellation()
                    self?.rates.append(latest.since(last))
                    if (self?.rates.count ?? 0) > 60 { self?.rates.removeFirst() }
                    last = latest
                    misses = 0
                } catch {
                    if Task.isCancelled { return }
                    // A Mac that just woke can be slow to answer. Only a stopped engine or session is certain.
                    let alive = engine.lifetime.process.isRunning && self?.network?.ready != false
                    if alive, misses < 5 { continue }
                    self?.lose(error)
                    return
                }
            }
        }
    }

    private static let noNetwork = Problem("Connect to Wi-Fi or Ethernet and disconnect any other VPN first.")

    private func startNetwork(_ plan: Plan, _ engine: Core) async throws {
        guard let link, link.physical else { throw Self.noNetwork }
        let request = NetworkRequest(
            id: UUID(), appPID: getpid(), corePID: engine.lifetime.process.processIdentifier,
            port: plan.port, link: link, gateway: plan.access)
        let service = try system.session()
        network = service
        try await service.start(request, on: system.link())
        guard core === engine else {
            try? await service.stop()
            throw CancellationError()
        }
    }

    // MARK: Changing how to connect

    /// Whether Span covers the whole Mac, or only apps pointed at its local proxy.
    func setWholeMac(_ on: Bool) {
        guard !busy, !sharing, on != prefs.wholeMac else { return }
        guard connected, var plan = running else {
            prefs.wholeMac = on
            return
        }
        guard !on || helperReady() else { return }
        plan.wholeMac = on
        prefs.wholeMac = on
        reconnect(to: plan, or: "Span couldn’t switch, so your earlier connection is back.") { $0.wholeMac = !on }
    }

    func setPort(_ port: Int) {
        guard !busy, port != prefs.port else { return }
        let old = prefs.port
        guard connected, var plan = running else {
            prefs.port = port
            return
        }
        guard isDemo || Loopback.canBind(port) else {
            problem = "Port \(port) is already in use. Choose another one."
            return
        }
        plan.port = port
        prefs.port = port
        reconnect(to: plan, or: "Span couldn’t change the port, so your earlier connection is back.") { $0.port = old }
    }

    /// Start sharing, or take up changes to who may connect. Both work from here whether or not Span is connected.
    func share() {
        guard !busy else { return }
        guard connected, var plan = running else {
            // A decision made now replaces whatever Span was trying to bring back.
            if recovery != nil { stopRecovering() }
            return setConnected(true, share: true)
        }
        guard gatewayAccess != .off, helperReady() else { return }
        let failure =
            plan.sharing
            ? "Span couldn’t update sharing, so the devices you allowed before are still connected."
            : "Span couldn’t start sharing, so your earlier connection is back."
        plan.wholeMac = true
        plan.access = gatewayAccess
        reconnect(to: plan, or: failure)
    }

    /// This Mac stays connected. If that fails, it disconnects and never goes back to sharing.
    func stopSharing() {
        guard !busy, sharing, var plan = running else { return }
        plan.wholeMac = prefs.wholeMac
        plan.access = .off
        prefs.resume?.access = .off
        reconnect(to: plan, or: nil)
    }

    /// Replace the network session and keep the engine, its server and its traffic history.
    /// `failure` tells someone that the earlier plan is back. Without it there is no going back.
    private func reconnect(to next: Plan, or failure: String?, undo: @escaping (inout Preferences) -> Void = { _ in }) {
        #if DEBUG
            if isDemo { return reconnectDemo(to: next) }
        #endif
        guard let old = running, let engine = core else { return }
        operation = "Reconnecting…"
        reconnecting = true
        Task {
            await catchUp()
            do {
                do { try await move(to: next, engine) } catch let reason {
                    guard core === engine else { return }
                    guard let failure else { throw reason }
                    try await move(to: old, engine)
                    undo(&prefs)
                    problem = "\(failure) \(Self.message(for: reason))"
                }
                guard core === engine else { return }
                reconnecting = false
                operation = nil
            } catch {
                guard core === engine else { return }
                undo(&prefs)
                reconnecting = false
                lose(error, sharing: failure != nil && old.sharing)
            }
        }
    }

    private func move(to plan: Plan, _ engine: Core) async throws {
        // Forget the session first, so its end isn't taken for a lost connection.
        let session = network
        network = nil
        try await session?.stop()
        if plan.wholeMac {
            // macOS takes a moment to settle after a session ends.
            var now = system.link()
            for _ in 0..<20 where now?.physical != true {
                try await Task.sleep(for: .milliseconds(100))
                now = system.link()
            }
            guard !plan.sharing || now == link else {
                throw Problem("The network changed. Review device access before sharing.")
            }
            link = now
            guard link?.physical == true else { throw Self.noNetwork }
        }
        guard let server = selected else { throw Problem("Select a server.") }
        try await update(engine, wholeMac: plan.wholeMac, server: server)
        if await engine.port != plan.port { try await engine.listen(port: plan.port) }
        guard core === engine else { throw CancellationError() }
        if plan.wholeMac { try await startNetwork(plan, engine) }
        running = plan
        remember(plan)
    }

    private func disconnect(quietly: Bool = false) async {
        attempt = nil
        operation = quietly && recovery != nil ? "Reconnecting…" : "Disconnecting…"
        monitor?.cancel()
        monitor = nil
        // Work still under way sees that its engine is no longer the one in use.
        let (engine, session) = (core, network)
        (core, network) = (nil, nil)
        do { try await session?.stop() } catch { if !quietly { report(error) } }
        await engine?.stop()
        activeServerID = nil
        applied = nil
        started = nil
        running = nil
        reconnecting = false
        rates = []
        operation = nil
    }
    func shutdown() {
        maintenance?.cancel()
        attempt?.cancel()
        recovery?.cancel()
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
