import AppKit
import CryptoKit
import ShaxKit
import Testing

@testable import Shax

@Test func menuBarClicksHonorSecondaryButtonAndModifiers() {
    #expect(MenuBarClick(right: false, modifiers: []) == .panel)
    #expect(MenuBarClick(right: false, modifiers: [.option]) == .toggle)
    #expect(MenuBarClick(right: false, modifiers: [.control]) == .context)
    #expect(MenuBarClick(right: true, modifiers: [.option]) == .context)
    #expect(MenuBarClick(right: false, modifiers: [.control, .option]) == .context)
}

@Test @MainActor func recentChoicesAreSealedBoundedAndSurviveRestart() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let vault = Vault(location: root.appending(path: "profiles"), key: SymmetricKey(size: .bits256))
    var prefs = samplePrefs()
    let feed = prefs.feeds[1]
    for city in ["London", "Osaka", "Paris"] {
        prefs.feeds[1].servers.append(Server(id: feed.prefix + city, city: city, transport: "Trojan"))
    }
    // The first release didn't store any recent IDs.
    let original = try JSONEncoder().encode(prefs)
    #expect(!String(decoding: original, as: UTF8.self).contains("recentServerIDs"))
    try vault.write(try JSONDecoder().decode(Preferences.self, from: original))
    let model = AppModel(vault: vault)
    for i in [1, 2, 4, 0, 4] { model.pick(model.servers[i].id) }
    model.pick("unknown-server")
    #expect(model.quickServers.map(\.city) == ["Paris", "Tokyo", "London"])
    let reopened = AppModel(vault: vault)
    #expect(reopened.quickServers == model.quickServers)
    let bytes = try Data(contentsOf: vault.location)
    #expect(bytes.range(of: Data((feed.prefix + "Paris").utf8)) == nil)
    reopened.prefs.feeds[1].servers.removeLast()
    reopened.prefs.pruneServerHistory()
    #expect(!reopened.quickServers.contains { $0.city == "Paris" })
    reopened.remove(feed.id)
    #expect(reopened.quickServers.map(\.city) == ["Tokyo"])
    reopened.remove(reopened.prefs.feeds[0].id)
    #expect(reopened.quickServers.isEmpty && !reopened.canToggleConnection)
}

@Test @MainActor func fixedSpeedLabelIsOptInAndDoesNotStoreRates() throws {
    let suite = "local.shax.test.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let options = MenuBarOptions(defaults: defaults)
    #expect(!options.showSpeeds)
    options.showSpeeds = true
    #expect(MenuBarOptions(defaults: defaults).showSpeeds)
    #expect(ShaxMenuIcon.image(frame: 0, rates: nil).size.width == 18)
    let idle = ShaxMenuIcon.image(frame: 0, rates: .zero)
    let active = ShaxMenuIcon.image(frame: 10, rates: Rates(down: 1_234_567, up: 1_201))
    #expect(active.isTemplate && idle.isTemplate)
    #expect(active.size.width > 18 && idle.size == active.size)
    #expect(Rates.speed(0) == "0 B/s")
    #expect(Rates.speed(999_999) == "1.0 MB/s")
    #expect(Rates.speed(1_234_567) == "1.2 MB/s")
    #expect(Rates.speed(.infinity) == "0 B/s")
    #expect(QuickControls.elapsed(32) == "<1m")
    #expect(QuickControls.elapsed(5022) == "1h 23m")
}

@Test @MainActor func menuControlsRespectBusyStateAndEditors() {
    let model = AppModel(settings: samplePrefs())
    #expect(model.canToggleConnection == model.hasEngine)
    model.panel = .details
    #expect(!model.canToggleConnection)
    model.panel = nil
    model.operation = "Switching…"
    #expect(!model.canToggleConnection && model.menuStatus == "Switching…")
    model.pick(model.servers[1].id)
    #expect(model.selected?.city == "Tokyo")
}

#if DEBUG
@Test @MainActor func demoExercisesEveryTrayStateWithoutNetworkChanges() async throws {
    let model = AppModel.demo()
    defer { model.shutdown() }
    #expect(model.isDemo && model.connected && model.prefs.mode == .tun && model.rates.count == 60)
    model.pick(model.servers[2].id)
    #expect(model.selected?.city == "Singapore")
    model.testLatency()
    #expect(model.prefs.preferredID == model.servers[2].id && model.selected?.city == "Singapore")
    #expect(model.quickServers.map(\.city) == ["Singapore", "Tokyo", "Osaka"])
    let original = try #require(model.selectedFeed)
    let start = model.started
    model.renameSubscription(original.id, to: "Vacation")
    #expect(model.connected && model.started == start)
    #expect(model.selectedFeed?.name == "Vacation" && model.selected?.city == "Singapore")
    for mode in Mode.allCases {
        model.setConnected(false)
        while model.busy { await Task.yield() }
        #expect(!model.connected && model.rates.isEmpty && model.menuStatus == "Disconnected")
        model.prefs.mode = mode
        model.setConnected(true)
        #expect(model.menuStatus == (mode == .local ? "Listening" : "Connected"))
    }
    model.setConnected(false)
    while model.busy { await Task.yield() }
    model.setConnected(true, share: true)
    #expect(model.sharing && model.menuStatus == "Sharing" && model.connectedCount == 2)
    model.setConnected(false)
    while model.busy { await Task.yield() }
    #expect(!model.sharing && model.connectedCount == 0)
    let before = model.prefs.feeds[0].updated
    model.refresh(model.prefs.feeds)
    #expect(!model.busy && model.prefs.feeds[0].updated == before)
    await #expect(throws: Problem.self) { try await model.add(Subscription(name: "Other", payload: Data())) }
}
#endif
