import CryptoKit
import Foundation
import ShaxKit
import Testing

@testable import Shax

@Suite(.enabled(if: EngineLocation.binary != nil))
struct ReliabilityTests {
    /// A small provider becomes available before a large one. Both must be selectable.
    @Test func launchWaitsForEverySubscription() async throws {
        func links(_ count: Int, _ name: String) -> Data {
            Data((0..<count).map { "trojan://example@127.0.0.1:28443?sni=example.org#\(name)\($0)" }
                .joined(separator: "\n").utf8)
        }
        var prefs = Preferences()
        prefs.feeds = [
            Subscription(name: "Small", payload: links(1, "Small")),
            Subscription(name: "Large", payload: links(6000, "Large")),
        ]
        for _ in 0..<3 {
            let engine = Core()
            let servers = try await engine.launch(prefs)
            #expect(servers.count == 6001)
            if let last = servers.last { try await engine.select(last.id) }
            await engine.stop()
        }
    }

    @Test func oneUnusableSubscriptionDoesNotBlockTheOthers() async throws {
        var prefs = Preferences()
        prefs.feeds = [
            Subscription(name: "Broken", payload: Data("<html>not a profile</html>".utf8)),
            Subscription(name: "Good", payload: Data("trojan://a@127.0.0.1:28443?sni=example.org#Good".utf8)),
        ]
        let engine = Core()
        let servers = try await engine.launch(prefs)
        #expect(servers.map(\.city) == ["Good"])
        try await engine.select(servers[0].id)
        await engine.stop()
    }

    @Test @MainActor func unreachableServersAreMarkedFailed() async throws {
        var prefs = Preferences()
        prefs.feeds = [Subscription(name: "Offline", payload: Data(
            "trojan://example@127.0.0.1:9?sni=example.org#Offline".utf8))]
        prefs.feeds[0].servers = [
            Server(id: prefs.feeds[0].prefix + "Offline", city: "Offline", transport: "Trojan", latency: 20)
        ]
        let model = AppModel(settings: prefs)
        model.testLatency()
        for _ in 0..<200 where model.busy { try await Task.sleep(for: .milliseconds(50)) }
        #expect(model.problem == nil, "\(model.problem ?? "")")
        #expect(model.servers.first?.delayText == "Failed")
    }

    @Test @MainActor func scheduledRefreshFailsQuietlyAndRefreshKeepsLatency() async throws {
        let model = AppModel(settings: samplePrefs())
        let feed = model.prefs.feeds[0]
        func settle() async throws {
            for _ in 0..<200 where !model.refreshingFeeds.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
            try #require(model.refreshingFeeds.isEmpty)
        }
        model.refresh([feed], scheduled: true) { _ in throw Problem("The provider returned HTTP 403.") }
        try await settle()
        #expect(model.problem == nil && model.refreshFailures == [feed.id])
        #expect(model.prefs.feeds[0].servers == feed.servers)
        model.refresh([feed]) { _ in throw Problem("The provider returned HTTP 403.") }
        try await settle()
        #expect(model.problem?.contains("Tokyo") == true && model.problem?.contains("HTTP 403") == true)
        model.refresh([feed]) { _ in
            Data("trojan://a@127.0.0.1:28443?sni=example.org#Tokyo\ntrojan://a@127.0.0.1:28443?sni=example.org#New".utf8)
        }
        try await settle()
        #expect(model.refreshFailures.isEmpty)
        #expect(model.prefs.feeds[0].servers.map(\.latency) == [40, nil])
    }

    @Test @MainActor func cancelledImportAddsNothingAndCleansUp() async throws {
        let model = AppModel()
        let payload = Data("trojan://example@127.0.0.1:28443?sni=example.org#Demo".utf8)
        let task = Task { try await model.add(Subscription(name: "Demo", payload: payload)) }
        while !model.busy { await Task.yield() }
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
        #expect(model.empty && !model.busy && model.page == .connection)
    }

    /// Drive the real engine over loopback. No system network settings change.
    @Test @MainActor func realConnectionsCanBeCancelledLostAndRestored() async throws {
        var prefs = Preferences()
        prefs.feeds = [
            Subscription(name: "Local", payload: Data("trojan://example@127.0.0.1:28443?sni=example.org#One".utf8))
        ]
        let model = AppModel()
        defer { model.shutdown() }
        func settle() async throws {
            for _ in 0..<200 where model.busy { try await Task.sleep(for: .milliseconds(25)) }
        }
        prefs.feeds = [try await model.prepare(prefs.feeds[0])]
        prefs.preferredID = prefs.servers.first?.id
        prefs.wholeMac = false
        prefs.port = try freePort()
        model.prefs = prefs
        var notices = 0
        model.notifyLoss = { _ in notices += 1 }

        model.toggleConnection()
        while model.core == nil { await Task.yield() }
        let engine = try #require(model.core)
        #expect(model.linkState == .connecting)
        model.toggleConnection()
        try await settle()
        #expect(model.linkState == .disconnected && model.problem == nil && model.core == nil)
        #expect(!engine.lifetime.process.isRunning && !Loopback.socksHandshake(prefs.port))
        #expect(!FileManager.default.fileExists(atPath: engine.lifetime.directory.path))

        model.toggleConnection()
        try await settle()
        try #require(model.linkState == .connected, "\(model.problem ?? "no status")")
        model.core?.lifetime.end()
        for _ in 0..<200 where model.loss == nil { try await Task.sleep(for: .milliseconds(25)) }
        try await settle()
        #expect(model.linkState == .lost && !model.connected && notices == 1 && model.problem == nil)
        model.toggleConnection()
        try await settle()
        #expect(model.linkState == .connected && model.loss == nil && Loopback.socksHandshake(prefs.port))
        model.toggleConnection()
        try await settle()
        #expect(model.linkState == .disconnected && notices == 1)
    }

    @Test func latencyTestDoesNotBlockLiveTraffic() async throws {
        let slow = try FixtureServer(marker: "204", delay: 1.5)
        defer { slow.stop() }
        var prefs = Preferences()
        prefs.feeds = [Subscription(name: "Slow", payload: Data("""
            proxies:
            - {name: "Slow", type: http, server: 127.0.0.1, port: \(slow.port)}
            """.utf8))]
        let engine = Core()
        _ = try await engine.launch(prefs)
        async let delays = engine.latencies(target: "http://127.0.0.1:\(slow.port)/")
        try await Task.sleep(for: .milliseconds(200))
        let start = ContinuousClock.now
        _ = try await engine.totals()
        #expect(ContinuousClock.now - start < .milliseconds(800))
        #expect(try await delays.count == 1)
        await engine.stop()
    }
}

@Test func pastedAddressesBecomeDomains() {
    for text in ["github.com", " GitHub.com ", "https://github.com/foo?a=b#c", "github.com/foo", "*.github.com",
                 "github.com:443", "http://github.com.", "https://user:pass@github.com/"] {
        #expect(Rule.domain(from: text) == "github.com", "\(text)")
    }
    #expect(Rule.domain(from: "https://пример.рф/") == "xn--e1afmkfd.xn--p1ai")
    for text in ["", "hello world", "localhost", "https://", "192.168.1.1", "-bad.com", "a,b.com"] {
        #expect(Rule.domain(from: text) == nil, "\(text)")
    }
}

@Test func fastestServersComeFirstWithoutLosingAny() {
    let servers = [("Failed", 0), ("Untested", nil), ("Slow", 90), ("Fast", 12), ("Tie", 90)].map {
        Server(id: $0.0, city: $0.0, transport: "Trojan", latency: $0.1)
    }
    #expect(Subscription.fastestFirst(servers).map(\.city) == ["Fast", "Slow", "Tie", "Untested", "Failed"])
}

@Test @MainActor func displayChoicesSurviveRelaunch() throws {
    let suite = "local.shax.test.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = AppModel()
    model.restoreLayout(from: defaults)
    #expect(model.trafficExpanded)
    model.trafficExpanded = false
    let next = AppModel()
    next.restoreLayout(from: defaults)
    #expect(!next.trafficExpanded)
}

#if DEBUG
@Test @MainActor func sharingLeavesTheSavedChoiceAlone() async {
    let model = AppModel.demo()
    defer { model.shutdown() }
    model.setConnected(false)
    while model.busy { await Task.yield() }
    model.prefs.wholeMac = false
    model.setConnected(true, share: true)
    #expect(model.sharing && model.wholeMac && !model.prefs.wholeMac)
    model.setConnected(false)
    while model.busy { await Task.yield() }
    #expect(!model.wholeMac)
}
#endif
