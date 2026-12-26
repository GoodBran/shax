import Foundation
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
    /// The servers the running engine knows, with the details it was given.
    private var engineServers: [String: ServerValues]?
    /// Connection details by server name, read once for each version of a subscription.
    private var details = [UUID: (updated: Date, values: Task<[String: ServerValues], Never>)]()
    /// Subscriptions whose last refresh failed. Their previous servers stay available.
    private(set) var refreshFailures = Set<UUID>()
    /// The same for rule lists, and those being updated right now.
    private(set) var listFailures = Set<UUID>()
    private(set) var refreshingLists = Set<UUID>()
    /// What the running engine was told, to notice changes that wait for the next connection.
    private var engineRules: [String]?
    /// Lists of a model that saves nothing, such as the demo.
    private var looseLists = [UUID: RuleSet]()
    private var indexes = [UUID: (updated: Date, index: Task<RuleIndex?, Never>)]()
    private var providerRules = [UUID: (updated: Date, rules: Task<ProviderRules, Never>)]()
    private var retryListsAfter = Date.distantPast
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
        return sharing ? "Stop Sharing" : connected ? "Disconnect" : "Connect"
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
        details[id] = nil
        providerRules[id] = nil
        if openFeed == id { openFeed = nil }
    }

    /// The server in use stays as it is until the connection ends.
    func canChange(_ server: String) -> Bool { !busy && !storageReadFailed && !(connected && selected?.id == server) }

    func removeServer(_ id: String) {
        if canChange(id) { prefs.setRemoved(id, true) }
    }
    func restoreServers(in feed: UUID) {
        if !busy { prefs.restoreServers(in: feed) }
    }
    func setNote(_ id: String, _ note: Bool) {
        if canChange(id) { prefs.setNote(id, note) }
    }
    func save(_ edit: ServerEdit, region: String, for id: String) {
        guard canChange(id) else { return }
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

    var canEditLists: Bool { !busy && !storageReadFailed && prefs.policy == .rules }
    /// Lists can change while connected. The engine takes them up the next time it starts.
    var rulesWaiting: Bool { connected && engineRules.map { $0 != Self.stamp(prefs) } ?? false }
    private static func stamp(_ prefs: Preferences) -> [String] {
        prefs.activeLists.map { "\($0.id) \($0.destination) \($0.updated.timeIntervalSince1970)" } + prefs.activeProviders.map(\.id.uuidString)
    }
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
                    feed.payload = try await download(url)
                    let valid = try await Importer.parse(feed)
                    var update = prefs
                    update.feeds[i] = valid
                    update.pruneServerHistory()
                    update.repairSelection(from: i)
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
        if let engineServers, engineServers[id] != prefs.connection(of: id) {
            problem = "This server changed after you connected. Disconnect, then connect to it."
            return
        }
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
        // A server restored or changed since connecting isn't part of the engine's test.
        let tested = engineServers.map { known in Set(known.filter { prefs.connection(of: $0.key) == $0.value }.keys) }
        Task {
            do {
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
            _ = try await engine.launch(
                prefs, interface: mode == .tun ? link?.interface : nil, routing: try await routing())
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
            engineRules = Self.stamp(prefs)
            engineServers = Dictionary(prefs.servers.map { ($0.id, prefs.connection(of: $0.id)) }) { first, _ in first }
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
        engineServers = nil
        engineRules = nil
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
