import Foundation
import ShaxKit

struct Totals: Sendable {
    let down, up: Int64
    let date = Date()
    func since(_ previous: Totals) -> Rates {
        let seconds = max(0.1, date.timeIntervalSince(previous.date))
        return Rates(
            down: Double(max(0, down - previous.down)) / seconds,
            up: Double(max(0, up - previous.up)) / seconds)
    }
}

/// Closing the write end (including on app crash) tells the child shell to stop its own core.
/// The wrapper never interprets a provider name, link or payload as shell input.
final class CoreLifetime: @unchecked Sendable {
    let directory = URL(filePath: "/private/tmp/shax-core-\(UUID().uuidString)", directoryHint: .isDirectory)
    let process = Process()
    private let pipe = Pipe()
    private let lock = NSLock()
    private var closed = false

    func run() throws {
        guard let path = EngineLocation.binary else {
            throw Problem("Mihomo was not found. Install Mihomo or Clash Verge in Applications.")
        }
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = [
            "-c",
            #"""
            umask 077
            cd "$1" || exit 1
            "$2" -d "$1" -f "$1/config.yaml" </dev/null &
            child=$!
            finish() {
                kill -TERM "$child" 2>/dev/null || :
                wait "$child" 2>/dev/null || :
                /bin/rm -f ./config.yaml ./s*.provider ./cache.db ./api.sock
                /bin/rmdir "$1" 2>/dev/null || :
            }
            trap finish EXIT
            trap 'exit 0' INT TERM HUP
            read -r end || :
            """#, "shax-core", directory.path, path,
        ]
        process.environment = ["HOME": directory.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        process.standardInput = pipe
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    func end() {
        lock.withLock {
            guard !closed else { return }
            closed = true
            try? pipe.fileHandleForWriting.close()
        }
    }
    deinit { end() }
}

actor Core {
    nonisolated let lifetime = CoreLifetime()
    private nonisolated var controller: Controller {
        Controller(socketPath: lifetime.directory.appending(path: "api.sock").path)
    }
    private var known: Set<String> = []
    private var stopRequested = false

    /// Changed servers, in a small provider of their own under the same names.
    struct Edited { let file: Data, names: Set<String> }

    /// Matches these names exactly, whatever symbols a provider put in them.
    static func pattern(_ names: Set<String>) -> String {
        let parts = names.sorted().map { name in
            name.unicodeScalars.map { mark in
                mark.isASCII && !mark.properties.isAlphabetic && !("0"..."9").contains(mark)
                    ? String(format: "\\x%02x", mark.value) : String(mark)
            }.joined()
        }
        return "^(?:" + parts.joined(separator: "|") + ")$"
    }

    static func configuration(
        _ settings: Preferences, interface: String? = nil, edited: [UUID: Edited] = [:],
        routing: Routing = Routing()
    ) throws -> Data {
        var providers: [String: Any] = [:]
        func add(_ feed: Subscription, _ name: String, without hidden: Set<String> = []) {
            var overrides: [String: Any] = ["additional-prefix": feed.prefix]
            if let interface { overrides["interface-name"] = interface }
            var provider: [String: Any] = [
                "type": "file", "path": name + ".provider",
                "health-check": ["enable": false], "override": overrides,
                "exclude-type": "direct|reject|reject-drop|pass|dns|compatible",
            ]
            if !hidden.isEmpty { provider["exclude-filter"] = pattern(hidden) }
            providers[name] = provider
        }
        for feed in settings.feeds {
            let changed = edited[feed.id]?.names ?? []
            for name in sources(feed, changed) {
                add(feed, name, without: name == feed.provider ? feed.hiddenNames.union(changed) : [])
            }
        }
        let selector: [String: Any] = [
            "type": "select", "name": "Shax",
            "use": settings.feeds.flatMap { sources($0, edited[$0.id]?.names ?? []) },
        ]
        var result: [String: Any] = [
            "mode": "rule", "log-level": "silent", "mixed-port": 0, "allow-lan": false,
            "external-controller-unix": "api.sock", "find-process-mode": "off", "ipv6": true,
            "profile": ["store-selected": false, "store-fake-ip": false],
            "proxy-providers": providers, "proxy-groups": [selector], "rules": settings.coreRules(routing),
        ]
        var lists: [String: Any] = [:]
        for (name, behavior, _) in ruleFiles(settings, routing) {
            lists[name] = ["type": "file", "behavior": behavior, "format": "text", "path": name + ".provider"]
        }
        if !lists.isEmpty { result["rule-providers"] = lists }
        if let interface {
            // Bind the real outbound sockets to the physical link, outside the TUN.
            result["interface-name"] = interface
            let resolvers = ["https://1.1.1.1/dns-query#\(interface)", "https://8.8.8.8/dns-query#\(interface)"]
            result["dns"] =
                [
                    "enable": true, "ipv6": true, "nameserver": resolvers,
                    "proxy-server-nameserver": resolvers, "enhanced-mode": "redir-host",
                ] as [String: Any]
        }
        return try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    /// Mihomo rejects a provider with nothing left in it, so name only those with servers.
    private static func sources(_ feed: Subscription, _ changed: Set<String>) -> [String] {
        // Before the first read there is no list yet.
        let names = feed.provided == nil ? nil : Set(feed.servers.map { feed.original($0.id) })
        return (names?.subtracting(changed).isEmpty == true ? [] : [feed.provider])
            + (changed.isEmpty ? [] : [feed.provider + "e"])
    }

    private static func ruleFiles(
        _ settings: Preferences, _ routing: Routing
    ) -> [(name: String, behavior: String, data: Data)] {
        settings.activeLists.flatMap { list in
            (routing.lists[list.id]?.parts ?? []).map { (list.source($0.suffix), $0.behavior, $0.data) }
        }
    }

    func launch(
        _ settings: Preferences, interface: String? = nil, routing: Routing = Routing()
    ) async throws -> [Server] {
        let folder = lifetime.directory
        let invalid = Problem(
            "Mihomo found no usable servers. Use a Clash profile with proxies, a share link, or a Base64 subscription."
        )
        guard !settings.feeds.isEmpty else { throw invalid }
        var edited = [UUID: Edited]()
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
            for feed in settings.feeds {
                try Subscription.checked(feed.payload).write(
                    to: folder.appending(path: feed.provider + ".provider"))
                let changes = feed.connectionEdits
                if !changes.isEmpty, let copy = try Profile(feed.payload).replacing(changes) {
                    try copy.file.write(to: folder.appending(path: feed.provider + "e.provider"))
                    edited[feed.id] = Edited(file: copy.file, names: copy.names)
                }
            }
            let expected = settings.feeds.map { ($0, Self.sources($0, edited[$0.id]?.names ?? [])) }
            guard expected.contains(where: { !$0.1.isEmpty }) else { throw invalid }
            try Self.configuration(settings, interface: interface, edited: edited, routing: routing).write(to: folder.appending(path: "config.yaml"))
            let ruleFiles = Self.ruleFiles(settings, routing)
            for file in ruleFiles { try file.data.write(to: folder.appending(path: file.name + ".provider")) }
            try lifetime.run()
            // The API answers before every provider has loaded. Give the slower ones time to finish,
            // but don't let one unusable subscription hold up the others.
            var usable = [Server]()
            var partial = 0
            for _ in 0..<100 {
                try Task.checkCancellation()
                guard !stopRequested, lifetime.process.isRunning else { throw invalid }
                if let info = try? controller.request("/providers/proxies", timeout: 1),
                    let providers = info["providers"] as? [String: [String: Any]]
                {
                    var all: [Server] = []
                    var ids = Set<String>()
                    var pending = false
                    for (feed, source) in expected.flatMap({ pair in pair.1.map { (pair.0, $0) } }) {
                        let nodes = providers[source]?["proxies"] as? [[String: Any]] ?? []
                        if nodes.isEmpty { pending = true }
                        for node in nodes {
                            guard let id = node["name"] as? String, id.hasPrefix(feed.prefix),
                                let type = node["type"] as? String, !ids.contains(id)
                            else { continue }
                            let name = String(id.dropFirst(feed.prefix.count))
                            guard !name.isEmpty else { continue }
                            ids.insert(id)
                            all.append(Server(id: id, city: name, transport: Self.displayType(type)))
                        }
                    }
                    // Never start with a list missing. Its rules would silently not apply.
                    if !all.isEmpty, rulesReady(ruleFiles.map(\.name)) {
                        partial += 1
                        known = ids
                        usable = all
                        if !pending || partial > 50 { return usable }
                    }
                }
                try await Task.sleep(for: .milliseconds(40))
            }
            guard !usable.isEmpty else {
                throw ruleFiles.isEmpty ? invalid : Problem("Mihomo couldn’t load your servers and rule lists. Try again, or turn off a list.")
            }
            return usable
        } catch {
            await stop()
            throw error
        }
    }

    private func rulesReady(_ names: [String]) -> Bool {
        if names.isEmpty { return true }
        guard let info = try? controller.request("/providers/rules", timeout: 1),
            let providers = info["providers"] as? [String: [String: Any]]
        else { return false }
        return names.allSatisfy { (providers[$0]?["ruleCount"] as? Int ?? 0) > 0 }
    }

    private static func displayType(_ type: String) -> String {
        switch type.lowercased() {
        case "shadowsocksr": "ShadowsocksR (SSR)"
        case "http", "socks5", "vless", "tuic": type.uppercased()
        default: type
        }
    }

    func select(_ id: String) throws {
        guard known.contains(id) else { throw Problem("Select a server from the current subscription.") }
        _ = try controller.request("/proxies/Shax", method: "PUT", body: ["name": id])
        guard try controller.request("/proxies/Shax")["now"] as? String == id else {
            throw Problem("The engine could not select that server.")
        }
    }

    func listen(port: Int) async throws {
        guard Loopback.canBind(port) else {
            throw Problem("Port \(port) is unavailable. Choose another port in Connection.")
        }
        _ = try controller.request("/configs", method: "PATCH", body: ["mixed-port": port])
        for _ in 0..<30 {
            if Loopback.socksHandshake(port) { return }
            try await Task.sleep(for: .milliseconds(40))
        }
        throw Problem("The local proxy did not start on port \(port).")
    }

    /// Runs outside the actor so live traffic and session checks continue during a slow test.
    @concurrent nonisolated func latencies(
        target: String = "https://www.gstatic.com/generate_204"
    ) async throws -> [String: Int] {
        guard let encoded = target.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
            throw Problem("Invalid latency URL.")
        }
        let path = "/group/Shax/delay?timeout=5000&url=\(encoded)&expected=204"
        // Mihomo answers 504 when no server responds. That is a result, not an engine failure.
        let result = try controller.request(path, timeout: 45, accepting: 504)
        return result.compactMapValues { $0 as? Int }
    }

    func totals() throws -> Totals {
        let response = try controller.request("/connections")
        guard let down = response["downloadTotal"] as? Int64, let up = response["uploadTotal"] as? Int64 else {
            throw Problem("The proxy engine stopped responding.")
        }
        return Totals(down: down, up: up)
    }

    func stop() async {
        stopRequested = true
        lifetime.end()
        // A cancelled import still has to wait for its engine to exit.
        await Task.detached { [lifetime] in
            for _ in 0..<80 {
                if !lifetime.process.isRunning { break }
                try? await Task.sleep(for: .milliseconds(25))
            }
        }.value
        if !lifetime.process.isRunning { try? FileManager.default.removeItem(at: lifetime.directory) }
    }
}
