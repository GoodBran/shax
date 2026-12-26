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

@Test @MainActor func menuBarPanelOpensOverFullScreenApps() {
    #expect(QuickPanel.behavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary]))
}

@Test @MainActor func menuBarPanelIgnoresOnlyTheClickThatClosedIt() {
    let model = AppModel(settings: samplePrefs())
    let panel = QuickPanel { QuickCard(model: model, options: model.menuOptions, toggle: {}, open: { _ in }) }
    let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let icon = NSRect(x: 700, y: 870, width: 30, height: 30)
    var closed = 0
    panel.didClose = { closed += 1 }
    // Opening from the keyboard or a script may come without a mouse event.
    panel.open(under: icon, in: screen, at: 0)
    #expect(panel.isOpen)
    panel.close(animated: false)
    panel.close(animated: false)
    #expect(!panel.isOpen && closed == 1)
}

@Test func menuBarPanelStaysUnderItsIconAndOnScreen() {
    let screen = NSRect(x: 1470, y: -124, width: 1920, height: 1080)
    func left(_ x: CGFloat) -> CGFloat {
        QuickPanel.place(under: NSRect(x: x, y: 926, width: 34, height: 30), in: screen).x
    }
    #expect(left(2473) == 2490 - QuickCard.width / 2)
    #expect(left(1475) == screen.minX + 8 && left(3380) == screen.maxX - 8 - QuickCard.width)
    // A hidden menu bar reports an icon above the screen.
    let hidden = QuickPanel.place(under: NSRect(x: 2473, y: 980, width: 34, height: 30), in: screen)
    #expect(hidden.y == screen.maxY - 5)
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
    #expect(model.otherServers.map(\.city) == ["Tokyo", "Hong Kong", "London"])
    let reopened = AppModel(vault: vault)
    #expect(reopened.otherServers == model.otherServers)
    let bytes = try Data(contentsOf: vault.location)
    #expect(bytes.range(of: Data((feed.prefix + "Paris").utf8)) == nil)
    reopened.prefs.feeds[1].servers.removeLast()
    reopened.prefs.pruneServerHistory()
    #expect(!reopened.otherServers.contains { $0.city == "Paris" })
    reopened.remove(feed.id)
    #expect(reopened.otherServers.isEmpty && reopened.selected?.city == "Tokyo")
    reopened.remove(reopened.prefs.feeds[0].id)
    #expect(reopened.otherServers.isEmpty && !reopened.canToggleConnection)
}

@Test @MainActor func fixedSpeedLabelIsOptInAndDoesNotStoreRates() throws {
    let suite = "local.shax.test.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let options = MenuBarOptions(defaults: defaults)
    #expect(!options.showSpeeds)
    options.showSpeeds = true
    #expect(MenuBarOptions(defaults: defaults).showSpeeds)
    #expect(ShaxMenuIcon.image(ShaxMenuIcon.image(for: .disconnected), rates: nil).size.width == 18)
    let idle = ShaxMenuIcon.image(ShaxMenuIcon.image(for: .disconnected), rates: .zero)
    let active = ShaxMenuIcon.image(
        ShaxMenuIcon.image(for: .connected), rates: Rates(down: 1_234_567, up: 1_201))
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
    #expect(model.otherServers.map(\.city) == ["Tokyo", "Hong Kong", "San Francisco"])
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

@Test @MainActor func demoCanCancelLoseAndReconnect() async throws {
    let model = AppModel.demo(delay: .milliseconds(80))
    defer { model.shutdown() }
    var notices = [String]()
    model.notifyLoss = { notices.append($0) }
    func settle() async throws { while model.busy { try await Task.sleep(for: .milliseconds(5)) } }

    // An asked-for disconnection is never reported as a loss.
    model.toggleConnection()
    try await settle()
    #expect(model.linkState == .disconnected && notices.isEmpty)

    model.toggleConnection()
    #expect(model.linkState == .connecting && model.toggleTitle == "Cancel" && model.canToggleConnection)
    model.toggleConnection()
    #expect(!model.connecting && !model.canToggleConnection)
    try await settle()
    #expect(model.linkState == .disconnected && model.problem == nil && notices.isEmpty)

    model.setConnected(true, share: true)
    try await settle()
    #expect(model.linkState == .connected && model.sharing)
    model.loseDemoConnection()
    #expect(model.linkState == .lost && model.menuStatus == "Connection lost" && notices.count == 1)
    try await settle()
    #expect(!model.connected && !model.sharing && model.linkState == .lost)
    #expect(model.toggleTitle == "Reconnect" && model.problem == nil)
    // Reconnecting restores sharing, because that is what was interrupted.
    model.toggleConnection()
    try await settle()
    #expect(model.linkState == .connected && model.sharing && model.loss == nil)

    model.loseDemoConnection()
    try await settle()
    model.dismissLoss()
    #expect(model.linkState == .disconnected && model.toggleTitle == "Connect" && notices.count == 2)
}

@Test @MainActor func oneClickConnectsOrSwitches() async throws {
    let model = AppModel.demo(delay: .milliseconds(40))
    defer { model.shutdown() }
    func settle() async throws { while model.busy { try await Task.sleep(for: .milliseconds(5)) } }
    func other() throws -> Server { try #require(model.otherServers.first) }

    // Connected: switch without reconnecting.
    let start = model.started
    let first = try other()
    model.connect(to: first.id)
    #expect(model.selected == first && model.connected && model.started == start)

    model.setConnected(false)
    try await settle()
    let second = try other()
    model.connect(to: second.id)
    #expect(model.selected == second && model.linkState == .connecting)
    // A second click can't change the destination halfway.
    model.connect(to: first.id)
    #expect(model.selected == second)
    try await settle()
    #expect(model.linkState == .connected && !model.sharing)

    // After a loss it reconnects, and resumes sharing if that was interrupted.
    model.setConnected(false)
    try await settle()
    model.setConnected(true, share: true)
    try await settle()
    model.loseDemoConnection()
    try await settle()
    model.connect(to: first.id)
    try await settle()
    #expect(model.linkState == .connected && model.sharing && model.selected == first)

    // An open editor blocks connecting, as it does for the Connect button.
    model.setConnected(false)
    try await settle()
    model.panel = .details
    model.connect(to: second.id)
    #expect(model.selected == second && model.linkState == .disconnected)
}
#endif
