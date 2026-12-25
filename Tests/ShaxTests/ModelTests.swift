import CryptoKit
import Foundation
import ShaxKit
import Testing

@testable import Shax

let homeLAN = Link(
    service: "primary", interface: "en0", address: "192.168.2.25", mask: "255.255.255.0", router: "192.168.2.1")

func samplePrefs() -> Preferences {
    var p = Preferences()
    for (name, proto, delay) in [("Tokyo", "Trojan", 40), ("Hong Kong", "ShadowsocksR (SSR)", 30)] {
        var feed = Subscription(
            name: name, url: URL(string: "https://example.com/feed?token=secret-example-key"),
            payload: Data("sensitive-nodes".utf8))
        feed.servers = [Server(id: feed.prefix + name, city: name, transport: proto, latency: delay)]
        p.feeds.append(feed)
    }
    p.preferredID = p.servers.first?.id
    return p
}

@Test @MainActor func startsDisconnectedAndNavigationRemembersVisits() {
    let model = AppModel()
    #expect(model.empty && !model.connected && !model.sharing)
    #expect(model.header == .overview && model.prefs.mode == .local)
    model.goBack()
    #expect(model.page == .connection && !model.canGoBack)
    model.page = .servers
    model.page = .servers
    model.page = .gateway
    model.goBack()
    #expect(model.page == .servers && model.canGoForward)
    model.goForward()
    #expect(model.page == .gateway && !model.canGoForward)
    model.goBack()
    model.page = nil
    #expect(model.page == .servers && model.canGoForward)
    model.page = .rules
    model.goForward()
    #expect(model.page == .rules && !model.canGoForward)
    model.goBack()
    model.goBack()
    #expect(model.page == .connection && !model.canGoBack)
    model.setConnected(true)
    #expect(!model.connected && model.panel == .addSubscription)
}

@Test @MainActor func sidebarSearchReflectsTheCurrentSettings() {
    let model = AppModel(settings: samplePrefs())
    func results(_ text: String) -> [Page] { Page.allCases.filter { model.matches($0, search: text) } }
    #expect(results("  ") == Page.allCases)
    #expect(results("  dns ") == [.gateway])
    #expect(results("TUN") == [.connection])
    #expect(results("ssR") == [.servers])
    #expect(results("example.com") == [.subscriptions])
    #expect(results("secret-example-key").isEmpty)
    model.remove(model.prefs.feeds[0].id)
    #expect(results("tokyo").isEmpty)
    #expect(model.selectedFeed?.name == "Hong Kong")
}

@Test func linkValidationAndRedaction() {
    #expect(Subscription.host(from: "https://demo.example/link?key=private") == "demo.example")
    for link in [
        "https://", "https://user:pass@example.com/feed", "http://example.org", "not a link",
        "file:///private/tmp/feed",
    ] {
        #expect(Subscription.validatedURL(link) == nil)
    }
    #expect(throws: Problem.self) { try Subscription.checked(Data()) }
    #expect(throws: Problem.self) { try Subscription.checked(Data(repeating: 0, count: Subscription.limit + 1)) }
}

@Test func persistenceIsSealedAndAuthenticated() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let vault = Vault(location: dir.appending(path: "profiles"), key: SymmetricKey(size: .bits256))
    try vault.write(samplePrefs())
    var data = try Data(contentsOf: vault.location)
    #expect(data.range(of: Data("secret-example-key".utf8)) == nil)
    #expect(data.range(of: Data("sensitive-nodes".utf8)) == nil)
    #expect(try vault.read().feeds[0].url?.query == "token=secret-example-key")
    data[data.count / 2] ^= 1
    try data.write(to: vault.location)
    #expect(throws: (any Error).self) { try vault.read() }
}

@Test func selectionAndLatency() {
    var prefs = samplePrefs()
    #expect(prefs.selected?.city == "Tokyo")
    prefs.preferredID = nil
    #expect(prefs.selected?.city == "Hong Kong")
    prefs.updateLatencies([prefs.servers[0].id: 244])
    #expect(prefs.selected?.city == "Tokyo")
    prefs.remove(prefs.feeds[0].id)
    #expect(prefs.selected?.city == "Hong Kong")
    prefs.remove(prefs.feeds[0].id)
    #expect(prefs.selected == nil)
}

@Test func domainRoutingMatchesCompiledPolicy() {
    var prefs = Preferences()
    prefs.rules = [
        Rule(domain: "example.org", destination: .direct), Rule(domain: "ads.example.org", destination: .block),
    ]
    #expect(prefs.route(for: "a.ADS.example.org ") == .block)
    #expect(prefs.route(for: "fakeads.example.org") == .direct)
    #expect(prefs.route(for: "notexample.org") == .proxy)
    #expect(prefs.route(for: "https://example.org") == nil)
    #expect(
        prefs.coreRules == [
            "DOMAIN-SUFFIX,ads.example.org,REJECT", "DOMAIN-SUFFIX,example.org,DIRECT", "MATCH,Shax",
        ])
    prefs.policy = .all
    #expect(prefs.route(for: "ads.example.org") == .proxy)
    #expect(prefs.coreRules == ["MATCH,Shax"])
}

@Test func networkRequestScopeAndAddressChecks() throws {
    #expect(homeLAN.accepts("192.168.2.31"))
    for value in [
        "192.168.2.0", "192.168.2.1", "192.168.2.25", "192.168.2.255", "192.168.1.42",
        "192.168.2.042", "2001:db8::1", "bad", "192.168.2.42\npass",
    ] { #expect(!homeLAN.accepts(value)) }
    let req = NetworkRequest(
        id: UUID(), appPID: 10, corePID: 11, mode: .tun, port: 17890, link: homeLAN, clients: ["192.168.2.31"])
    try req.validate(current: homeLAN)
    #expect(throws: Problem.self) { try req.validate(current: nil) }
    #expect(throws: Problem.self) { try req.filter(tunnel: "utun2\npass") }
    #expect(try req.filter(tunnel: "utun2").contains("192.168.2.31"))
    let config = try #require(JSONSerialization.jsonObject(with: req.bridgeConfiguration()) as? [String: Any])
    #expect(config["external-controller"] == nil && config["external-controller-unix"] == nil)
    #expect(config["proxy-providers"] == nil)
    #expect(config["allow-lan"] as? Bool == false)
    #expect((config["dns"] as? [String: Any])?["listen"] as? String == "192.168.2.25:53")
}

@Test func configurationIsIsolatedFromProviderContent() throws {
    let prefs = samplePrefs()
    let config = try Core.configuration(prefs)
    let text = String(decoding: config, as: UTF8.self)
    #expect(!text.contains("sensitive-nodes") && !text.contains("secret-example-key"))
    let object = try #require(JSONSerialization.jsonObject(with: config) as? [String: Any])
    #expect(object["external-controller"] == nil)
    #expect(object["external-controller-unix"] as? String == "api.sock")
    #expect(object["allow-lan"] as? Bool == false)
    #expect(object["mixed-port"] as? Int == 0)
    #expect(object["tun"] == nil)
}

@Test func adminLauncherCompilesWithoutExecutingAndRejectsChangedHelper() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let req = NetworkRequest(
        id: UUID(), appPID: 10, corePID: 11, mode: .tun, port: 17890, link: homeLAN, clients: ["192.168.2.31"])
    let fixture = dir.appending(path: "Path with 'quotes' & spaces")
    let data = Data("test-only".utf8)
    try data.write(to: fixture)
    let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    let script = try NetworkSession.script(req, helper: fixture, engine: fixture, pinned: digest)
    #expect(throws: Problem.self) {
        try NetworkSession.script(req, helper: fixture, engine: fixture, pinned: "bad")
    }
    let file = dir.appending(path: "test.applescript")
    try script.write(to: file, atomically: true, encoding: .utf8)
    let compiler = Process()
    compiler.executableURL = URL(filePath: "/usr/bin/osacompile")
    compiler.arguments = ["-o", dir.appending(path: "dry-run.scpt").path, file.path]
    try compiler.run()
    compiler.waitUntilExit()
    #expect(compiler.terminationStatus == 0)
}

@Test @MainActor func portEditorOnlyAcceptsUsablePortNumbers() {
    #expect(PortEditor.port(from: "1024") == 1024)
    #expect(PortEditor.port(from: "17890") == 17890)
    #expect(PortEditor.port(from: "65535") == 65535)
    for invalid in ["", "0", "-1", "1.5", "1023", "65536", "12,345", "12a34", "+1024", "99999999999999999999"] {
        #expect(PortEditor.port(from: invalid) == nil)
    }
}

@Test @MainActor func overviewUsesTheSelectedProfileAndLocalAddress() {
    let model = AppModel(settings: samplePrefs())
    #expect(model.trafficExpanded)
    #expect(model.localAddress == "127.0.0.1:17890")
    let other = model.servers[1]
    model.pick(other.id)
    #expect(model.selectedFeed?.name == "Hong Kong")
    #expect(model.selected?.transport == other.transport)
    model.prefs.port = 8181
    #expect(model.localAddress == "127.0.0.1:8181")
    #expect(!model.connected)
}
