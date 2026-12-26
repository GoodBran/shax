import CryptoKit
import Darwin
import Foundation
import ShaxKit
import Testing

@testable import Shax

// Acts as either a plain HTTP endpoint or an HTTP CONNECT upstream. Never dials another host.
final class FixtureServer: @unchecked Sendable {
    let descriptor: Int32
    let port: Int
    let marker: String
    let delay: TimeInterval
    /// The default delay stays above the controller's millisecond precision and its zero/failure sentinel.
    init(marker: String, delay: TimeInterval = 0.025) throws {
        self.marker = marker
        self.delay = delay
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
        guard ok, Darwin.listen(fd, 5) == 0 else {
            close(fd)
            throw Problem("Loopback unavailable")
        }
        descriptor = fd
        port = Int(UInt16(bigEndian: address.sin_port))
        DispatchQueue.global().async { [self] in
            while true {
                let peer = accept(descriptor, nil, nil)
                if peer < 0 { return }
                DispatchQueue.global().async { self.respond(peer) }
            }
        }
    }
    func stop() {
        shutdown(descriptor, SHUT_RDWR)
        close(descriptor)
    }
    private func respond(_ client: Int32) {
        defer { close(client) }
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var yes: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4)
        func write(_ text: String) {
            let bytes = Array(text.utf8)
            _ = send(client, bytes, bytes.count, 0)
        }
        func readHeader() -> String {
            var bytes = [UInt8](repeating: 0, count: 4096)
            var result = ""
            while result.count < 32768 && !result.contains("\r\n\r\n") {
                let n = recv(client, &bytes, bytes.count, 0)
                if n <= 0 { break }
                result += String(decoding: bytes[0..<n], as: UTF8.self)
            }
            return result
        }
        if readHeader().hasPrefix("CONNECT ") {
            write("HTTP/1.1 200 Connection Established\r\n\r\n")
            _ = readHeader()
        }
        if marker == "204" {
            Thread.sleep(forTimeInterval: delay)
            write("HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n")
        } else {
            write("HTTP/1.1 200 OK\r\nContent-Length: \(marker.utf8.count)\r\nConnection: close\r\n\r\n\(marker)")
        }
    }
}

func requestVia(_ port: Int, url: String, socks: Bool = false) throws -> String {
    let client = Process()
    client.executableURL = URL(filePath: "/usr/bin/curl")
    client.arguments = [
        "-q", "-sf", "--max-time", "3", "--noproxy", "", "--proxy",
        "\(socks ? "socks5h" : "http")://127.0.0.1:\(port)", url,
    ]
    let pipe = Pipe()
    client.standardOutput = pipe
    client.standardError = FileHandle.nullDevice
    try client.run()
    let output = pipe.fileHandleForReading.readDataToEndOfFile()
    client.waitUntilExit()
    return String(decoding: output, as: UTF8.self)
}

func freePort() throws -> Int {
    for _ in 0..<80 {
        let port = Int.random(in: 20000...49000)
        if Loopback.canBind(port) { return port }
    }
    throw Problem("No free test port.")
}

@Suite(.serialized, .enabled(if: EngineLocation.binary != nil))
struct EngineTests {
    @Test func localTrojanAndShadowsocksRoundTrips() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let tls = Process()
        tls.executableURL = URL(filePath: "/usr/bin/openssl")
        tls.arguments = ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj", "/CN=localhost",
                         "-keyout", root.appending(path: "test.key").path, "-out", root.appending(path: "test.pem").path]
        tls.standardError = FileHandle.nullDevice
        try tls.run()
        tls.waitUntilExit()
        try #require(tls.terminationStatus == 0)
        let token = UUID().uuidString
        let a = try freePort()
        var b = try freePort()
        while a == b { b = try freePort() }
        let config = """
        log-level: error
        listeners:
        - name: private-trojan
          type: trojan
          listen: 127.0.0.1
          port: \(a)
          users: [{username: test, password: \(token)}]
          certificate: ./test.pem
          private-key: ./test.key
        - name: private-ss
          type: shadowsocks
          listen: 127.0.0.1
          port: \(b)
          cipher: aes-256-gcm
          password: \(token)
        rules:
        - IP-CIDR,127.0.0.1/32,DIRECT,no-resolve
        - MATCH,REJECT
        """
        try config.write(to: root.appending(path: "config.yaml"), atomically: true, encoding: .utf8)
        let inbound = Process()
        inbound.executableURL = URL(filePath: try #require(EngineLocation.binary))
        inbound.arguments = ["-d", root.path]
        try inbound.run()
        defer { if inbound.isRunning { inbound.terminate(); inbound.waitUntilExit() } }
        for _ in 0..<60 {
            if !Loopback.canBind(a) && !Loopback.canBind(b) { break }
            try await Task.sleep(for: .milliseconds(40))
        }
        // The self-signed certificate is valid only in this disposable, loopback-only test.
        let profile = """
        proxies:
        - {name: "A", type: trojan, server: 127.0.0.1, port: \(a), password: \(token), sni: localhost, skip-cert-verify: true}
        - {name: "B", type: ss, server: 127.0.0.1, port: \(b), cipher: aes-256-gcm, password: \(token)}
        """
        var prefs = Preferences()
        prefs.feeds = [Subscription(name: "Private", payload: Data(profile.utf8))]
        let target = try FixtureServer(marker: "received")
        defer { target.stop() }
        let url = "http://127.0.0.1:\(target.port)/"
        let engine = Core()
        let nodes = try await engine.launch(prefs)
        try #require(nodes.count == 2 && inbound.isRunning)
        let port = try freePort()
        try await engine.select(nodes[0].id)
        try await engine.listen(port: port)
        #expect(try requestVia(port, url: url) == "received")
        try await engine.select(nodes[1].id)
        #expect(try requestVia(port, url: url) == "received")
        inbound.terminate()
        inbound.waitUntilExit()
        #expect(try requestVia(port, url: url).isEmpty)
        try await engine.select(nodes[0].id)
        #expect(try requestVia(port, url: url).isEmpty)
        await engine.stop()
    }
    @Test @MainActor func appImportsConnectsPersistsAndStops() async throws {
        let a = try FixtureServer(marker: "204")
        defer { a.stop() }
        let origin = try FixtureServer(marker: "direct")
        defer { origin.stop() }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = Vault(location: folder.appending(path: "v1.sealed"), key: .init(size: .bits256))
        let yaml = """
            proxies:
            - {name: "One", type: http, server: 127.0.0.1, port: \(a.port)}
            """
        let profile = Subscription(name: "Local", payload: Data(yaml.utf8))
        let model = AppModel(vault: vault)
        defer { model.shutdown() }
        try await model.add(profile)
        #expect(model.page == .servers && model.selected?.city == "One")
        #expect(model.prefs.wholeMac && !model.connected)
        // Exercise the real loopback listener without asking for system network access.
        model.prefs.wholeMac = false
        let port = try freePort()
        model.prefs.port = port
        model.prefs.defaultPath = .direct
        model.setConnected(true)
        for _ in 0..<120 where model.busy { try await Task.sleep(for: .milliseconds(50)) }
        try #require(model.connected, "\(model.problem ?? "no status")")
        model.renameSubscription(profile.id, to: "Local testing")
        #expect(model.selectedFeed?.name == "Local testing" && model.selected?.city == "One")
        let url = "http://127.0.0.1:\(origin.port)/"
        #expect(try requestVia(port, url: url) == "direct")
        // Speeds are read once a second, and later than that on a busy Mac.
        func measured() -> Bool { model.rates.contains { $0.down > 0 && $0.up > 0 } }
        for _ in 0..<200 where !measured() { try await Task.sleep(for: .milliseconds(50)) }
        #expect(measured())
        model.setConnected(false)
        for _ in 0..<100 where model.busy { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!model.connected && !Loopback.socksHandshake(port))
        let reopened = AppModel(vault: vault)
        #expect(!reopened.connected && reopened.prefs.port == port && reopened.selected?.city == "One")
        #expect(!reopened.prefs.wholeMac && reopened.selectedFeed?.name == "Local testing")
        let core = Core()
        let nodes = try await core.launch(reopened.prefs)
        let delays = try await core.latencies(target: url)
        await core.stop()
        #expect((delays[nodes[0].id] ?? 0) > 0, "Observed test delays: \(delays)")
    }
    @Test func mixedProxyForwardsThroughSelectedServerAndBlocks() async throws {
        let a = try FixtureServer(marker: "via-first")
        defer { a.stop() }
        let b = try FixtureServer(marker: "via-second")
        defer { b.stop() }
        let origin = try FixtureServer(marker: "direct-origin")
        defer { origin.stop() }
        let profile = """
            mixed-port: 9
            allow-lan: true
            rules: [MATCH,DIRECT]
            proxies:
            - {name: "Test A", type: http, server: 127.0.0.1, port: \(a.port)}
            - {name: "Test B", type: http, server: 127.0.0.1, port: \(b.port)}
            - {name: "Tokyo", type: trojan, server: 127.0.0.1, port: 18001, password: example, sni: example.com}
            - {name: "Hong Kong", type: ssr, server: 127.0.0.1, port: 18002, cipher: aes-128-cfb, password: example, obfs: plain, protocol: origin}
            """
        let feed = try await Importer.parse(Subscription(name: "Check", payload: Data(profile.utf8)))
        #expect(feed.servers.map(\.transport) == ["HTTP", "HTTP", "Trojan", "ShadowsocksR (SSR)"])
        var prefs = Preferences()
        prefs.feeds = [feed]
        prefs.rules = [Rule(domain: "blocked.invalid", destination: .block)]
        let engine = Core()
        let servers = try await engine.launch(prefs)
        let port = try freePort()
        try await engine.select(servers[0].id)
        try await engine.listen(port: port)
        #expect(Loopback.socksHandshake(port))
        let url = "http://127.0.0.1:\(origin.port)/"
        #expect(try requestVia(port, url: url) == "via-first")
        try await engine.select(servers[1].id)
        #expect(try requestVia(port, url: url, socks: true) == "via-second")
        #expect(try requestVia(port, url: "http://blocked.invalid/").isEmpty)
        try await Task.sleep(for: .milliseconds(300))
        let activity = try await engine.totals()
        #expect(activity.up > 0 && activity.down > 0)
        await engine.stop()
        #expect(!Loopback.socksHandshake(port))
        #expect(!FileManager.default.fileExists(atPath: engine.lifetime.directory.path))
    }

    @Test @MainActor func refreshAllReusesTheKeyFromLaunch() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "v1.sealed")
        let key = SymmetricKey(size: .bits256)
        try Vault(location: file, key: key).write(samplePrefs())
        var lookups = 0
        let model = AppModel(vault: Vault(location: file) { allowCreation in
            lookups += 1
            guard !allowCreation, lookups == 1 else { throw Problem("Unexpected key request") }
            return key
        })
        // Replace only the HTTPS download. Parse both feeds and persist them as in a real refresh.
        let payload = Data("trojan://fixture@127.0.0.1:28443?sni=example.org#Updated".utf8)
        model.refresh(model.prefs.feeds) { _ in payload }
        for _ in 0..<200 where !model.refreshingFeeds.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        try #require(model.refreshingFeeds.isEmpty && model.problem == nil)
        #expect(lookups == 1)
        let saved = try Vault(location: file, key: key).read()
        #expect(saved.servers.map(\.city) == ["Updated", "Updated"])
        #expect(saved.feeds.allSatisfy { $0.payload == payload })
    }

    @Test @MainActor func reviewingImportDoesNotCommitOrDuplicateTheSubscription() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = Vault(location: folder.appending(path: "v1.sealed"), key: .init(size: .bits256))
        try vault.write(samplePrefs())
        let sealed = try Data(contentsOf:vault.location)
        let model = AppModel(vault: vault)
        let before = model.servers
        let selected = try #require(model.selected)
        let payload = Data("trojan://example@127.0.0.1:28443?sni=example.org#Osaka".utf8)
        let input = Subscription(name: "Travel", payload: payload, refresh: .manual)
        let preview = try await model.prepare(input)
        #expect(FeedSummary(preview, prefs: model.prefs).codes == ["JP"])
        #expect(model.servers == before && model.selected == selected && !model.busy)
        #expect(try Data(contentsOf:vault.location) == sealed)
        try model.savePrepared(preview)
        #expect(throws: Problem.self) { try model.savePrepared(preview) }
        #expect(model.selected == selected && model.page == .servers)
        let saved = try vault.read()
        #expect(saved.servers == before + preview.servers)
        #expect(saved.feeds.last?.payload == payload)
    }

    @Test @MainActor func namedProfileCanBeImportedAndRenamed() async throws {
        let model = AppModel()
        let payload = Data("trojan://example@127.0.0.1:28443?sni=example.org#Demo".utf8)
        let name = Subscription.displayName("  Travel  ", fallback: "Server")
        #expect(Subscription.displayName(" \n", fallback: "Local Routes") == "Local Routes")
        try await model.add(Subscription(name: name, payload: payload, refresh: .manual))
        let feed = try #require(model.selectedFeed)
        #expect(feed.name == "Travel" && model.prefs.wholeMac && !model.connected)
        model.renameSubscription(feed.id, to: "Weekend")
        #expect(model.selectedFeed?.name == "Weekend")
        #expect(model.selected?.id == feed.servers.first?.id)
        #expect(model.selectedFeed?.payload == payload)
    }

    @Test func base64AndShareLinks() async throws {
        let raw = "trojan://example@127.0.0.1:28443?sni=example.org#Demo"
        for input in [Data(raw.utf8), Data(raw.utf8).base64EncodedData()] {
            let feed = try await Importer.parse(Subscription(name: "Test", payload: input))
            #expect(feed.servers.first?.transport == "Trojan")
        }
    }

    @Test func rejectsUnusableAndPreventsPortCollision() async throws {
        let server = try FixtureServer(marker: "occupied")
        defer { server.stop() }
        #expect(!Loopback.canBind(server.port))
        await #expect(throws: Problem.self) {
            try await Importer.parse(Subscription(name: "Broken", payload: Data("<html>not a profile</html>".utf8)))
        }
    }

    @Test func tunnelConfigurationPassesMihomoValidationWithoutActivation() throws {
        let req = NetworkRequest(
            id: UUID(), appPID: 10, corePID: 11, port: 17890, link: homeLAN, gateway: .selected(["192.168.2.31"]))
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = directory.appending(path: "test.yaml")
        try req.bridgeConfiguration().write(to: config)
        let process = Process()
        process.executableURL = URL(filePath: try #require(EngineLocation.binary))
        process.arguments = ["-t", "-d", directory.path, "-f", config.path]
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }
}
