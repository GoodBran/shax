import Foundation
import ShaxKit

enum Page: String, CaseIterable, Identifiable {
    case connection = "Connection"
    case servers = "Servers"
    case subscriptions = "Subscriptions"
    case gateway = "Gateway"
    case rules = "Rules"
    var id: Self { self }
    var icon: String {
        switch self {
        case .connection: "bolt.horizontal.circle"
        case .servers: "server.rack"
        case .subscriptions: "link"
        case .gateway: "personalhotspot"
        case .rules: "arrow.triangle.branch"
        }
    }
}

enum Policy: String, CaseIterable, Codable {
    case rules = "Use Rules"
    case all = "Proxy All"
}
enum Refresh: String, CaseIterable, Codable {
    case sixHours = "Every 6 hours"
    case daily = "Daily"
    case manual = "Manually"
    var interval: TimeInterval? {
        switch self {
        case .manual: nil
        case .daily: 86400
        case .sixHours: 21600
        }
    }
}
struct Server: Identifiable, Equatable, Codable, Sendable {
    let id: String
    let city: String
    let transport: String
    var latency: Int?
    var location: String { city }
    var delayText: String {
        guard let latency else { return "—" }
        return latency > 0 ? "\(latency) ms" : "Failed"
    }
}

struct Subscription: Identifiable, Codable, Sendable {
    var id = UUID()
    var name: String
    var url: URL?
    var payload: Data
    var servers: [Server] = []
    var refresh: Refresh = .daily
    var updated: Date = .now
    var host: String { url?.host ?? "Local profile" }
    var provider: String { "s" + id.uuidString }
    var prefix: String { provider + ":" }

    static func validatedURL(_ text: String) -> URL? {
        let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: link), parts.scheme?.lowercased() == "https",
            parts.user == nil, parts.password == nil, let host = parts.host,
            !host.isEmpty, parts.fragment == nil,
            let url = parts.url
        else { return nil }
        return url
    }
    static func host(from text: String) -> String? { validatedURL(text)?.host }
    static let limit = 8 * 1024 * 1024
    static func checked(_ data: Data) throws -> Data {
        guard !data.isEmpty, data.count <= limit else {
            throw Problem("The profile must be between 1 byte and 8 MB.")
        }
        return data
    }
}

struct Device: Identifiable, Codable {
    var name: String
    let id: String  // IPv4 on the explicitly chosen network
    var allowed = true

    // Decorative only. The allowed address is the sole device identifier.
    var symbol: String {
        let label = name.lowercased()
        if label.contains("iphone") { return "iphone" }
        if label.contains("ipad") { return "ipad" }
        if label.contains("phone") { return "smartphone" }
        if label.contains("macbook") || label.contains("laptop") { return "laptopcomputer" }
        if label.contains("tv") { return "tv" }
        return "desktopcomputer"
    }
}
enum Destination: String, CaseIterable, Codable {
    case proxy = "Proxy"
    case direct = "Direct"
    case block = "Block"
    var target: String {
        switch self {
        case .proxy: "Shax"
        case .direct: "DIRECT"
        case .block: "REJECT"
        }
    }
}

struct Rule: Identifiable, Codable {
    var id = UUID()
    var domain: String
    var destination: Destination

    static func hostname(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard value.utf8.count <= 253,
            value.wholeMatch(of: /([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}/) != nil
        else { return nil }
        return value
    }
}

enum Panel: Identifiable, Hashable {
    case addSubscription, importProfile(URL), deviceSetup, addDevice, addRule, details
    var id: Self { self }
}

struct Preferences: Codable, Sendable {
    var feeds: [Subscription] = []
    var preferredID: String?
    var mode: Mode = .local
    var port = 17890
    var policy: Policy = .rules
    var devices: [Device] = []
    var deviceNetwork: Link?
    var rules: [Rule] = []
    var defaultPath: Destination = .proxy

    var servers: [Server] { feeds.flatMap(\.servers) }
    var selected: Server? {
        if let current = servers.first(where: { $0.id == preferredID }) { return current }
        return servers.filter { ($0.latency ?? 0) > 0 }.min { ($0.latency ?? .max) < ($1.latency ?? .max) }
            ?? servers.first
    }
    var orderedRules: [Rule] {
        policy == .all ? [] : rules.sorted { $0.domain.count > $1.domain.count }
    }
    var fallback: Destination { policy == .all ? .proxy : defaultPath }

    func route(for domain: String) -> Destination? {
        guard let name = Rule.hostname(domain) else { return nil }
        return orderedRules.first { name == $0.domain || name.hasSuffix("." + $0.domain) }?.destination ?? fallback
    }
    var coreRules: [String] {
        orderedRules.map { "DOMAIN-SUFFIX,\($0.domain),\($0.destination.target)" } + ["MATCH,\(fallback.target)"]
    }

    mutating func remove(_ id: UUID) {
        feeds.removeAll { $0.id == id }
        if !servers.contains(where: { $0.id == preferredID }) { preferredID = servers.first?.id }
    }
    mutating func updateLatencies(_ values: [String: Int]) {
        for i in feeds.indices {
            for j in feeds[i].servers.indices {
                feeds[i].servers[j].latency = values[feeds[i].servers[j].id] ?? 0
            }
        }
    }
}

struct Rates: Identifiable, Sendable {
    let id = UUID()
    let down, up: Double
    static let zero = Rates(down: 0, up: 0)
}
