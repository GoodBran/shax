import Foundation
import ShaxKit
import Testing

@testable import Shax

/// An HTTP proxy whose answers never end, to see whether an open download survives a change.
private final class EndlessServer: @unchecked Sendable {
    let port: Int
    private let descriptor: Int32

    init() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, size) == 0 && getsockname(fd, $0, &size) == 0
            }
        }
        guard ok, listen(fd, 5) == 0 else { throw Problem("Loopback unavailable") }
        descriptor = fd
        port = Int(UInt16(bigEndian: address.sin_port))
        Thread.detachNewThread {
            while true {
                let peer = accept(fd, nil, nil)
                if peer < 0 { return }
                Thread.detachNewThread { Self.serve(peer) }
            }
        }
    }
    func stop() {
        shutdown(descriptor, SHUT_RDWR)
        close(descriptor)
    }
    private static func serve(_ peer: Int32) {
        defer { close(peer) }
        var yes: Int32 = 1
        setsockopt(peer, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4)
        var bytes = [UInt8](repeating: 0, count: 4096)
        func write(_ text: String) -> Bool { send(peer, text, text.utf8.count, 0) > 0 }
        let count = recv(peer, &bytes, bytes.count, 0)
        guard count > 0 else { return }
        if String(decoding: bytes[..<count], as: UTF8.self).hasPrefix("CONNECT ") {
            guard write("HTTP/1.1 200 OK\r\n\r\n"), recv(peer, &bytes, bytes.count, 0) > 0 else { return }
        }
        guard write("HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n") else { return }
        while write("x") { Thread.sleep(forTimeInterval: 0.02) }
    }
}

/// A download through Span that runs until it's cut off.
private final class Download {
    private let client = Process()
    private let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    init(_ port: Int) throws {
        client.executableURL = URL(filePath: "/usr/bin/curl")
        client.arguments = [
            "-q", "-sN", "--max-time", "60", "--noproxy", "", "--proxy", "http://127.0.0.1:\(port)", "-o", file.path,
            "http://download.example/",
        ]
        try client.run()
    }
    private var size: Int { (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0 }
    /// Still receiving, not only still open.
    func flows() async throws -> Bool {
        let before = size
        for _ in 0..<60 where size <= before { try await Task.sleep(for: .milliseconds(50)) }
        return client.isRunning && size > before
    }
    func stop() {
        if client.isRunning { client.terminate() }
        client.waitUntilExit()
        try? FileManager.default.removeItem(at: file)
    }
}

private func profile(_ servers: [(String, Int)]) -> Data {
    Data(("proxies:\n" + servers.map { "- {name: \"\($0.0)\", type: http, server: 127.0.0.1, port: \($0.1)}" }
        .joined(separator: "\n")).utf8)
}

@Suite(.serialized, .enabled(if: EngineLocation.binary != nil))
struct LiveChangeTests {
    @Test func engineTakesUpEditsWithoutCuttingDownloads() async throws {
        let endless = try EndlessServer()
        defer { endless.stop() }
        let other = try FixtureServer(marker: "other")
        defer { other.stop() }
        var feed = try await Importer.parse(Subscription(
            name: "Plan", payload: profile([("Tokyo", endless.port), ("Osaka", other.port), ("剩余流量：9 GB", 9)])))
        #expect(feed.servers.map(\.city) == ["Tokyo", "Osaka"])
        let tokyo = feed.servers[0].id, osaka = feed.servers[1].id
        var prefs = Preferences()
        prefs.feeds = [feed]
        let list = RuleList(name: "Blocked", destination: .block)
        prefs.ruleLists = [list]
        var routing = Routing()
        routing.lists[list.id] = try RuleSet(Data("one.example".utf8))
        let engine = Core()
        _ = try await engine.launch(prefs, routing: routing)
        try await engine.select(tokyo)
        let port = try freePort()
        try await engine.listen(port: port)
        let download = try Download(port)
        defer { download.stop() }
        #expect(try await download.flows())

        // The list's contents, the provider's file with a new note, and a removed server: all without a break.
        routing.lists[list.id] = try RuleSet(Data("two.example".utf8))
        try await engine.update(prefs, routing: routing, server: tokyo)
        feed.take(try await Importer.parse(Subscription(
            id: feed.id, name: "Plan",
            payload: profile([("Tokyo", endless.port), ("Osaka", other.port), ("Kyoto", other.port), ("剩余流量：8 GB", 9)]))))
        prefs.feeds = [feed]
        try await engine.update(prefs, routing: routing, server: tokyo)
        prefs.setRemoved(osaka, true)
        try await engine.update(prefs, routing: routing, server: tokyo)
        #expect(try await download.flows())
        #expect(try requestVia(port, url: "http://two.example/").isEmpty)

        // A server that comes back, and a new rule, need a reload. Neither moves the selection.
        prefs.setRemoved(osaka, false)
        prefs.rules = [Rule(domain: "three.example", destination: .block)]
        try await engine.update(prefs, routing: routing, server: tokyo)
        let again = try Download(port)
        defer { again.stop() }
        #expect(try await again.flows())
        #expect(try requestVia(port, url: "http://three.example/").isEmpty)
        let kyoto = try #require(prefs.servers.first { $0.city == "Kyoto" }).id
        for id in [osaka, kyoto] {
            try await engine.update(prefs, routing: routing, server: id)
            #expect(try requestVia(port, url: "http://free.example/") == "other")
        }

        // What can't be used leaves everything as it was.
        var broken = prefs
        broken.feeds[0].payload = Data("proxies: [".utf8)
        await #expect(throws: (any Error).self) { try await engine.update(broken, routing: routing, server: tokyo) }
        #expect(try requestVia(port, url: "http://free.example/") == "other")
        #expect(try requestVia(port, url: "http://three.example/").isEmpty)
        await engine.stop()
        #expect(!FileManager.default.fileExists(atPath: engine.lifetime.directory.path))
    }

    @MainActor private func connected(_ servers: [(String, Int)], whole: Bool = false) async throws -> AppModel {
        var prefs = Preferences()
        prefs.feeds = [try await Importer.parse(Subscription(name: "Plan", payload: profile(servers)))]
        prefs.preferredID = prefs.servers.first?.id
        prefs.wholeMac = whole
        prefs.port = try freePort()
        return AppModel(settings: prefs)
    }
    @MainActor private func settle(_ model: AppModel, until done: () -> Bool = { true }) async throws {
        for _ in 0..<400 where model.busy || !done() { try await Task.sleep(for: .milliseconds(25)) }
    }

    @Test @MainActor func everythingStaysEditableWhileConnected() async throws {
        let a = try FixtureServer(marker: "first"), b = try FixtureServer(marker: "second")
        defer { a.stop(); b.stop() }
        let model = try await connected([("One", a.port), ("Two", b.port)])
        defer { model.shutdown() }
        model.setConnected(true)
        try await settle(model)
        try #require(model.connected, "\(model.problem ?? "no status")")
        let port = model.prefs.port, engine = try #require(model.core)
        let started = model.started
        func answer(_ host: String, _ port: Int) -> String { (try? requestVia(port, url: "http://\(host)/")) ?? "?" }
        #expect(answer("site.example", port) == "first")

        model.prefs.rules = [Rule(domain: "site.example", destination: .block)]
        try await settle(model) { answer("site.example", port).isEmpty }
        #expect(answer("site.example", port).isEmpty && answer("free.example", port) == "first")

        // Removing the server in use moves on to the next one.
        model.removeServer(model.servers[0].id)
        #expect(model.selected?.city == "Two")
        try await settle(model) { model.activeServerID == model.servers.first?.id }
        #expect(answer("free.example", port) == "second" && model.activeServerID == model.servers.first?.id)

        // A restored server can be used right away.
        model.restoreServers(in: model.prefs.feeds[0].id)
        model.pick(model.servers[0].id)
        try await settle(model)
        #expect(model.problem == nil && answer("free.example", port) == "first")

        let next = try freePort()
        model.setPort(next)
        try await settle(model)
        #expect(answer("free.example", next) == "first" && !Loopback.socksHandshake(port))
        #expect(model.core === engine && model.started == started && model.problem == nil)

        // Covering the whole Mac needs the helper. Without it, nothing changes yet.
        model.system.helper = { false }
        model.setWholeMac(true)
        #expect(model.panel == .networkHelper && !model.prefs.wholeMac && model.connected && !model.busy)
        model.panel = nil

        model.remove(model.prefs.feeds[0].id)
        try await settle(model) { !model.connected }
        #expect(!model.connected && model.empty && model.problem == nil && !engine.lifetime.process.isRunning)
    }

    @Test @MainActor func sharingAndCoverageSwitchInPlaceAndGoBackOnFailure() async throws {
        let service = TestService()
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { listener.invalidate() }
        let model = try await connected([("One", 9)])
        defer { model.shutdown() }
        model.system = .init(
            link: { homeLAN }, helper: { true },
            session: { NetworkSession(connection: NSXPCConnection(listenerEndpoint: listener.endpoint)) })
        var notices = 0
        model.notifyLoss = { _ in notices += 1 }
        model.setConnected(true)
        try await settle(model)
        try #require(model.connected, "\(model.problem ?? "no status")")
        let engine = try #require(model.core), started = model.started
        #expect(!model.wholeMac && service.sessions.isEmpty)

        model.setWholeMac(true)
        #expect(model.linkState == .connecting && model.reconnecting && !model.canToggleConnection)
        try await settle(model)
        #expect(model.wholeMac && service.sessions.map(\.gateway) == [.off] && model.linkState == .connected)

        model.prefs.deviceNetwork = homeLAN
        model.prefs.devices = [Device(name: "iPhone", id: "192.168.2.31")]
        model.share()
        try await settle(model)
        #expect(model.sharing && model.gatewayStatus == "1 device allowed" && service.stops == 1)
        // New devices wait for the update.
        model.prefs.devices.append(Device(name: "iPad", id: "192.168.2.32"))
        #expect(model.accessChanged && !model.isAllowed("192.168.2.32") && model.connectedCount == 1)

        // The helper turns it down, so the earlier session comes back.
        service.refuse("DNS port 53 is already in use.")
        model.share()
        try await settle(model)
        #expect(model.sharing && model.connectedCount == 1 && model.accessChanged && model.linkState == .connected)
        #expect(model.problem?.contains("port 53") == true && service.sessions.last?.gateway == .selected(["192.168.2.31"]))
        model.problem = nil
        model.share()
        try await settle(model)
        #expect(model.connectedCount == 2 && !model.accessChanged && model.problem == nil)

        model.stopSharing()
        try await settle(model)
        #expect(!model.sharing && model.connected && model.wholeMac && service.sessions.last?.gateway == .off)

        // The saved choice follows the connection back.
        let port = model.prefs.port
        service.refuse("No.")
        model.setPort(try freePort())
        try await settle(model)
        #expect(model.prefs.port == port && model.connected && Loopback.socksHandshake(port))
        model.problem = nil
        #expect(model.core === engine && model.started == started && notices == 0)

        // Neither works: say so once, and leave nothing running.
        service.refuse("No.", "Still no.")
        model.share()
        try await settle(model) { !model.connected }
        #expect(model.linkState == .lost && notices == 1 && model.loss?.reason == "Still no." && !model.sharing)
        #expect(!engine.lifetime.process.isRunning && service.stops == service.sessions.count)
    }

    @Test @MainActor func connectionAndSharingComeBackByThemselves() async throws {
        let service = TestService()
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { listener.invalidate() }
        let endpoint = listener.endpoint
        let model = try await connected([("One", 9)], whole: true)
        defer { model.shutdown() }
        var network: Link? = homeLAN
        var signature: String? = "home"
        let system = AppModel.System(
            link: { network }, helper: { true },
            session: { NetworkSession(connection: NSXPCConnection(listenerEndpoint: endpoint)) },
            signature: { _ in signature }, patience: .seconds(3))
        model.system = system
        model.readNetwork()
        var notices = [String]()
        model.notifyLoss = { notices.append($0) }
        model.prefs.deviceNetwork = homeLAN
        model.prefs.devices = [Device(name: "iPhone", id: "192.168.2.31"), Device(name: "TV", id: "192.168.2.32")]
        model.share()
        try await settle(model)
        try #require(model.sharing, "\(model.problem ?? "no status")")
        // Not approved yet, so an interruption must not let this one in.
        model.prefs.devices.append(Device(name: "New", id: "192.168.2.33"))

        // The network goes away, as it does in sleep, and then returns.
        network = nil
        service.end()
        try await settle(model) { model.waitingForNetwork }
        #expect(model.linkState == .connecting && model.menuStatus == "Waiting for network" && model.toggleTitle == "Cancel")
        // The router is only recognised a moment after the address is there.
        (network, signature) = (homeLAN, nil)
        try await Task.sleep(for: .seconds(1))
        #expect(!model.connected && model.recovering)
        signature = "home"
        try await settle(model) { model.connected }
        #expect(model.sharing && model.connectedCount == 2 && !model.isAllowed("192.168.2.33") && model.accessChanged)
        #expect(notices.isEmpty && model.problem == nil && model.loss == nil)

        // The engine crashes: same again. On a lookalike network only this Mac comes back.
        signature = "café"
        model.core?.lifetime.end()
        try await settle(model) { !model.connected }
        try await settle(model) { model.connected }
        #expect(model.connected && !model.sharing && model.prefs.resume?.signature == "home")

        // After a restart, home again.
        signature = "home"
        let saved = try JSONEncoder().encode(model.prefs)
        model.shutdown()
        var restored = try JSONDecoder().decode(Preferences.self, from: saved)
        restored.port = try freePort()
        let next = AppModel(settings: restored)
        defer { next.shutdown() }
        next.system = system
        next.resume()
        try await settle(next) { next.connected }
        #expect(next.sharing && next.connectedCount == 2 && next.problem == nil)

        // When it can't, say so once and keep trying until someone gives up.
        next.notifyLoss = { notices.append($0) }
        service.refuse("No.", "No.", "No.", "No.", "No.", "No.")
        service.end()
        try await settle(next) { next.loss != nil }
        #expect(next.linkState == .lost && notices == ["No."] && next.toggleTitle == "Reconnect")
        next.dismissLoss()
        try await settle(next)
        #expect(next.linkState == .disconnected && next.prefs.resume == nil && next.core == nil)

        // Disconnecting is a decision, so nothing comes back.
        next.setConnected(true)
        try await settle(next)
        next.setConnected(true)
        for _ in 0..<4 where !next.connected {
            next.setConnected(true)
            try await settle(next)
        }
        #expect(next.connected && next.prefs.resume != nil)
        next.problem = nil
        next.setConnected(false)
        try await settle(next)
        #expect(!next.connected && next.prefs.resume == nil && !next.recovering)
    }

    @Test func sessionsOutlastSleepButNotAnotherNetwork() {
        let other = Link(service: "wifi", interface: "en0", address: "10.0.0.9", mask: "255.255.255.0", router: "10.0.0.1")
        var steady = Continuity(homeLAN)
        let night = (0..<500).allSatisfy { _ in steady.holds(on: nil, tunnel: false) }
        let morning = steady.holds(on: homeLAN, tunnel: true)
        #expect(night && morning)
        let blip = [steady.holds(on: other, tunnel: true), steady.holds(on: homeLAN, tunnel: false), steady.holds(on: homeLAN, tunnel: true)]
        #expect(blip == [true, true, true])
        let gone = (0..<3).map { _ in steady.holds(on: other, tunnel: true) }
        #expect(gone == [true, true, false])
    }

    @Test @MainActor func refreshingWhileConnectedKeepsNewerEdits() async throws {
        let a = try FixtureServer(marker: "first"), b = try FixtureServer(marker: "second")
        defer { a.stop(); b.stop() }
        let model = try await connected([("One", a.port)])
        defer { model.shutdown() }
        model.prefs.feeds[0].url = URL(string: "https://provider.example/plan")
        model.setConnected(true)
        try await settle(model)
        try #require(model.connected, "\(model.problem ?? "no status")")
        let feed = model.prefs.feeds[0], renewed = profile([("Two", b.port)])
        model.refresh([feed]) { _ in
            try await Task.sleep(for: .milliseconds(300))
            return renewed
        }
        #expect(!model.busy && model.refreshingFeeds == [feed.id] && model.canToggleConnection)
        model.renameSubscription(feed.id, to: "Renamed")
        try await settle(model) { model.activeServerID?.hasSuffix("Two") == true }
        #expect(model.prefs.feeds[0].name == "Renamed" && model.selected?.city == "Two" && model.problem == nil)
        #expect(try requestVia(model.prefs.port, url: "http://free.example/") == "second")
    }
}
