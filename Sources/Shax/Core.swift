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

    static func configuration(_ settings: Preferences, interface: String? = nil) throws -> Data {
        var providers: [String: Any] = [:]
        for feed in settings.feeds {
            var overrides: [String: Any] = ["additional-prefix": feed.prefix]
            if let interface { overrides["interface-name"] = interface }
            providers[feed.provider] =
                [
                    "type": "file", "path": feed.provider + ".provider",
                    "health-check": ["enable": false], "override": overrides,
                    "exclude-type": "direct|reject|reject-drop|pass|dns|compatible",
                ] as [String: Any]
        }
        let selector: [String: Any] = ["type": "select", "name": "Shax", "use": settings.feeds.map(\.provider)]
        var result: [String: Any] = [
            "mode": "rule", "log-level": "silent", "mixed-port": 0, "allow-lan": false,
            "external-controller-unix": "api.sock", "find-process-mode": "off", "ipv6": true,
            "profile": ["store-selected": false, "store-fake-ip": false],
            "proxy-providers": providers, "proxy-groups": [selector], "rules": settings.coreRules,
        ]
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

    func launch(_ settings: Preferences, interface: String? = nil) async throws -> [Server] {
        let folder = lifetime.directory
        let invalid = Problem(
            "Mihomo found no usable servers. Use a Clash profile with proxies, a share link, or a Base64 subscription."
        )
        guard !settings.feeds.isEmpty else { throw invalid }
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
            for feed in settings.feeds {
                try Subscription.checked(feed.payload).write(
                    to: folder.appending(path: feed.provider + ".provider"))
            }
            try Self.configuration(settings, interface: interface).write(to: folder.appending(path: "config.yaml"))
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
                    for feed in settings.feeds {
                        let nodes = providers[feed.provider]?["proxies"] as? [[String: Any]] ?? []
                        for node in nodes {
                            guard let id = node["name"] as? String, id.hasPrefix(feed.prefix),
                                let type = node["type"] as? String, !ids.contains(id)
                            else { continue }
                            let name = String(id.dropFirst(feed.prefix.count))
                            guard !name.isEmpty else { continue }
                            ids.insert(id)
                            all.append(Server(id: id, city: name, transport: Self.displayType(type)))
                        }
                        if !ids.contains(where: { $0.hasPrefix(feed.prefix) }) { pending = true }
                    }
                    if !all.isEmpty {
                        partial += 1
                        known = ids
                        usable = all
                        if !pending || partial > 50 { return usable }
                    }
                }
                try await Task.sleep(for: .milliseconds(40))
            }
            guard !usable.isEmpty else { throw invalid }
            return usable
        } catch {
            await stop()
            throw error
        }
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
