import Foundation
import ShaxKit

enum Page: String, CaseIterable, Identifiable {
    case connection = "Connection"
    case servers = "Locations"
    case subscriptions = "Subscriptions"
    case gateway = "Gateway"
    case rules = "Rules"
    case settings = "Settings"
    var id: Self { self }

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
    /// Fastest first, then untested servers, then failures. Ties keep the provider's order.
    static func fastestFirst(_ servers: [Server]) -> [Server] {
        func rank(_ server: Server) -> Int {
            guard let latency = server.latency else { return Int.max - 1 }
            return latency > 0 ? latency : Int.max
        }
        return servers.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }
    var host: String { url?.host ?? "Local profile" }
    var provider: String { "s" + id.uuidString }
    var prefix: String { provider + ":" }

    static func displayName(_ input: String, fallback: String) -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? fallback : name
    }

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

    /// Accept what people paste from a browser, such as a full address or a wildcard.
    static func domain(from input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("*.") { text.removeFirst(2) }
        if let name = hostname(text) { return name }
        let link = text.contains("://") ? text : "https://" + text
        guard var host = URLComponents(string: link)?.encodedHost else { return nil }
        if host.hasSuffix(".") { host.removeLast() }
        return hostname(host)
    }

    static func hostname(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard value.utf8.count <= 253,
            value.wholeMatch(of: /([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+([a-z]{2,63}|xn--[a-z0-9-]{0,58}[a-z0-9])/)
                != nil
        else { return nil }
        return value
    }
}

enum Panel: Identifiable, Hashable {
    case editRule(UUID)
    case region(String)
    case networkHelper
    case addSubscription
    case importProfile(URL)
    case renameSubscription(UUID)
    case deviceSetup, addDevice, addRule, details
    var id: Self { self }
}

struct Preferences: Codable, Sendable {
    var feeds: [Subscription] = []
    var preferredID: String?
    // Older sealed profiles have no history. Keep provider-specific IDs in this same store.
    private(set) var recentServerIDs: [String]?
    // Where each choice sits on screen, so picking one moves the highlight and not the list.
    private(set) var homeOrder: [String]?
    var regionOverrides: [String: String]?
    var favorites: Set<String>?
    var mode: Mode = .tun
    var port = 17890
    var policy: Policy = .rules
    var devices: [Device] = []
    var deviceNetwork: Link?
    // Separate from the saved list so switching access modes never moves or erases it.
    var allDevicesNetwork: Link?
    var rules: [Rule] = []
    var defaultPath: Destination = .proxy

    var servers: [Server] { feeds.flatMap(\.servers) }
    var selected: Server? {
        // Older automatic selections stored the last server in history only.
        let all = servers
        let id = preferredID ?? recentServerIDs?.first
        return all.first { $0.id == id } ?? all.first
    }

    /// The latest server in each of three other locations. The current one shows elsewhere.
    ///
    /// A choice swaps places with the current location and the rest stay put. A location that isn't
    /// listed yet takes the place of the least recently used.
    func otherServers(current: Server?) -> [Server] {
        let all = servers
        func find(_ ids: [String]?) -> [Server] {
            (ids ?? []).compactMap { id in all.first { $0.id == id } }
        }
        let placed = find(homeOrder)
        var waiting = [Server]()
        var seen = Set([current].compactMap { $0.map(region) })
        for server in find(recentServerIDs) + placed + all {
            if seen.insert(region(for: server)).inserted { waiting.append(server) }
            if waiting.count == 3 { break }
        }
        var places = placed.map { old -> Server? in
            guard let match = waiting.firstIndex(where: { region(for: $0) == region(for: old) }) else { return nil }
            return waiting.remove(at: match)
        }
        for index in places.indices where places[index] == nil && !waiting.isEmpty {
            places[index] = waiting.removeFirst()
        }
        return places.compactMap { $0 } + waiting
    }

    mutating func rememberServer(_ id: String) {
        guard let server = servers.first(where: { $0.id == id }) else { return }
        // Start from what is on screen now, before this choice changes it.
        homeOrder = otherServers(current: selected).map(\.id)
        recentServerIDs = [id] + (recentServerIDs ?? []).filter { $0 != id }.prefix(2)
        homeOrder = otherServers(current: server).map(\.id)
    }

    mutating func pruneServerHistory() {
        let available = Set(servers.map(\.id))
        regionOverrides = regionOverrides?.filter { available.contains($0.key) }
        recentServerIDs?.removeAll { !available.contains($0) }
        homeOrder?.removeAll { !available.contains($0) }
    }
    var orderedRules: [Rule] {
        policy == .all ? [] : rules.sorted { $0.domain.count > $1.domain.count }
    }
    var fallback: Destination { policy == .all ? .proxy : defaultPath }

    func matchingRule(for name: String) -> Rule? {
        orderedRules.first { name == $0.domain || name.hasSuffix("." + $0.domain) }
    }
    func route(for domain: String) -> Destination? {
        guard let name = Rule.hostname(domain) else { return nil }
        return matchingRule(for: name)?.destination ?? fallback
    }
    var coreRules: [String] {
        orderedRules.map { "DOMAIN-SUFFIX,\($0.domain),\($0.destination.target)" } + ["MATCH,\(fallback.target)"]
    }

    mutating func remove(_ id: UUID) {
        feeds.removeAll { $0.id == id }
        pruneServerHistory()
        if let id = preferredID, !servers.contains(where: { $0.id == id }) { preferredID = servers.first?.id }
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
