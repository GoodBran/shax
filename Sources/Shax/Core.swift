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
    /// Where the local proxy listens. Zero before `listen`.
    private(set) var port = 0
    /// What the running engine was given.
    private var current: Setup?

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
        routing: Routing = Routing(), port: Int = 0, filtered: Bool = true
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
            if filtered, !hidden.isEmpty { provider["exclude-filter"] = pattern(hidden) }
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
            "mode": "rule", "log-level": "silent", "mixed-port": port, "allow-lan": false,
            "external-controller-unix": "api.sock", "find-process-mode": "off", "ipv6": true,
            // Kept in the engine's private folder, so a reload never passes through another server.
            "profile": ["store-selected": true, "store-fake-ip": false],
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

    private static let unusable = Problem(
        "Mihomo found no usable servers. Use a Clash profile with proxies, a share link, or a Base64 subscription.")

    /// Everything the engine reads from its folder.
    private struct Setup {
        var files = [String: Data]()
        var rules = [String]()
        var sources = [(feed: Subscription, names: [String])]()
        var config = Data()
        /// The configuration without the names it leaves out. Those change with every note a provider writes.
        var outline = Data()
        var hidden = [UUID: Set<String>]()
        var changed = [UUID: Set<String>]()
    }

    private static func setup(
        _ settings: Preferences, _ interface: String?, _ routing: Routing, port: Int
    ) throws -> Setup {
        guard !settings.feeds.isEmpty else { throw unusable }
        var next = Setup()
        var edited = [UUID: Edited]()
        for feed in settings.feeds {
            next.files[feed.provider + ".provider"] = try Subscription.checked(feed.payload)
            next.hidden[feed.id] = feed.hiddenNames
            let changes = feed.connectionEdits
            if !changes.isEmpty, let copy = try Profile(feed.payload).replacing(changes) {
                next.files[feed.provider + "e.provider"] = copy.file
                next.changed[feed.id] = copy.names
                edited[feed.id] = Edited(file: copy.file, names: copy.names)
            }
        }
        next.sources = settings.feeds.map { ($0, sources($0, edited[$0.id]?.names ?? [])) }
        guard next.sources.contains(where: { !$0.names.isEmpty }) else { throw unusable }
        for file in ruleFiles(settings, routing) {
            next.files[file.name + ".provider"] = file.data
            next.rules.append(file.name)
        }
        next.config = try configuration(settings, interface: interface, edited: edited, routing: routing, port: port)
        next.outline = try configuration(settings, interface: interface, edited: edited, routing: routing, filtered: false)
        return next
    }

    private func write(_ files: [String: Data]) throws {
        for (name, data) in files { try data.write(to: lifetime.directory.appending(path: name), options: .atomic) }
    }

    func launch(
        _ settings: Preferences, interface: String? = nil, routing: Routing = Routing()
    ) async throws -> [Server] {
        do {
            let next = try Self.setup(settings, interface, routing, port: 0)
            try FileManager.default.createDirectory(
                at: lifetime.directory, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
            try write(next.files)
            try write(["config.yaml": next.config])
            try lifetime.run()
            let servers = try await load(next)
            current = next
            return servers
        } catch {
            await stop()
            throw error
        }
    }

    /// Take up edits without a new engine. Open connections survive when only the contents of a file changed.
    func update(
        _ settings: Preferences, interface: String? = nil, routing: Routing = Routing(), server: String
    ) async throws {
        guard let old = current else { throw Problem("The proxy engine isn’t running.") }
        var next = try Self.setup(settings, interface, routing, port: port)
        let files = next.files.filter { old.files[$0.key] != $0.value }
        // A server that came back is still filtered out. One that left is simply not offered.
        let returning = next.sources.contains { feed, _ in
            guard let hidden = old.hidden[feed.id], !hidden.isEmpty else { return false }
            return feed.servers.contains { hidden.contains(feed.original($0.id)) }
        }
        let reload = next.outline != old.outline || next.changed != old.changed || returning
        if reload || !files.isEmpty {
            do {
                try write(files)
                if reload {
                    try write(["config.yaml": next.config])
                    try reloadConfiguration()
                } else {
                    next.hidden = old.hidden
                    try reread(files.keys, next)
                }
                _ = try await load(next, patient: false)
                current = next
            } catch {
                // Go on with what worked before.
                try? write(old.files.filter { next.files[$0.key] != $0.value })
                try? write(["config.yaml": old.config])
                if reload { try? reloadConfiguration() } else { try? reread(files.keys, old) }
                throw error
            }
            for name in old.files.keys where next.files[name] == nil {
                try? FileManager.default.removeItem(at: lifetime.directory.appending(path: name))
            }
        }
        if try controller.request("/proxies/Shax")["now"] as? String != server { try select(server) }
    }

    private func reloadConfiguration() throws {
        let path = lifetime.directory.appending(path: "config.yaml").path
        _ = try controller.request("/configs?force=false", method: "PUT", body: ["path": path], timeout: 20)
    }

    private func reread(_ files: some Sequence<String>, _ setup: Setup) throws {
        for file in files {
            let name = String(file.dropLast(".provider".count))
            let kind = setup.rules.contains(name) ? "rules" : "proxies"
            _ = try controller.request("/providers/\(kind)/\(name)", method: "PUT", timeout: 20)
        }
    }

    /// At launch the API answers before every provider has loaded. Give the slower ones time to finish,
    /// but don't let one unusable subscription hold up the others. Later updates load before they answer.
    private func load(_ setup: Setup, patient: Bool = true) async throws -> [Server] {
        var usable = [Server]()
        var partial = 0
        for _ in 0..<100 {
            try Task.checkCancellation()
            guard !stopRequested, lifetime.process.isRunning else { throw Self.unusable }
            if let info = try? controller.request("/providers/proxies", timeout: patient ? 1 : 5),
                let providers = info["providers"] as? [String: [String: Any]]
            {
                var all: [Server] = []
                var ids = Set<String>()
                var pending = false
                for (feed, source) in setup.sources.flatMap({ pair in pair.names.map { (pair.feed, $0) } }) {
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
                if !all.isEmpty, rulesReady(setup.rules) {
                    partial += 1
                    known = ids
                    usable = all
                    if !pending || !patient || partial > 50 { return usable }
                }
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        guard !usable.isEmpty else {
            throw setup.rules.isEmpty
                ? Self.unusable : Problem("Mihomo couldn’t load your servers and rule lists. Try again, or turn off a list.")
        }
        return usable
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
        self.port = port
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

    /// After a long sleep the far ends are gone. Apps open new connections at once instead of waiting on dead ones.
    func dropConnections() throws { _ = try controller.request("/connections", method: "DELETE") }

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
