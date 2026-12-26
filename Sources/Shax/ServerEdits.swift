import Foundation

/// What someone changed about one server. Anything left out follows the provider.
struct ServerEdit: Codable, Equatable, Sendable {
    var name: String?
    var connection: ServerValues?
    var isEmpty: Bool { name == nil && (connection ?? [:]).isEmpty }
    /// Why this can't be saved.
    var mistake: String? {
        if let port = connection?[.port], !(1...65535).contains(Int(port) ?? 0) { return "Use a port from 1 to 65535." }
        for value in [connection?[.address], connection?[.tlsName]].compactMap({ $0 })
        where value.contains(where: { $0.isWhitespace || "/@#?".contains($0) }) {
            return "Use a domain name or IP address, without a link or spaces."
        }
        return nil
    }
}

/// Something a provider wrote as a server's name, such as when the plan ends.
struct PlanNote: Identifiable, Equatable {
    let id: String
    let title: String
    let value: String?
    let symbol: String

    private static let expiry = Pattern("到期|过期|過期|有效期|expir(?:e|es|ed|y|ation)|valid until")
    private static let traffic = Pattern("流量|traffic|bandwidth|data left")
    private static let reset = Pattern("重置|resets?\\b")
    private static let fetched = Pattern("(?:获取|獲取|更新)时间|(?:获取|獲取|更新)時間|(?:last )?(?:updated|fetched)")
    private static let contact = Pattern(
        "官网|官網|网址|網址|客服|公告|交流群|qq ?群|tg ?群|telegram|https?://|www\\.|t\\.me/|(?:website|official site|support) ?[:：]")
    private static let date = Pattern("(\\d{4})[-/.年](\\d{1,2})[-/.月](\\d{1,2})")
    private static let amount = Pattern("\\d+(?:\\.\\d+)? ?[KMGTP]i?B\\b")
    private static let period = Pattern("\\d+ ?(?:天|日|days?\\b)|长期|長期|永久|never|unlimited")
    private static let left = Pattern("剩|remain|left|available")
    private static let used = Pattern("已用|used")

    /// Whether a name reads like a note and not a server.
    static func infer(_ text: String) -> Bool {
        if contact.matches(text) { return true }
        // A label followed by a full date, whatever the label says.
        if text.contains(where: { $0 == ":" || $0 == "：" }), date.matches(text) { return true }
        guard expiry.matches(text) || traffic.matches(text) || reset.matches(text),
            date.matches(text) || amount.matches(text) || period.matches(text)
        else { return false }
        // “Tokyo 2 TB traffic” is a server. “Traffic: 2 TB” isn't.
        return text.contains { $0 == ":" || $0 == "：" } || Regions.infer(amount.removed(from: text)) == Regions.unknown
    }

    init(id: String, text: String) {
        self.id = id
        let parts = text.split(maxSplits: 1, whereSeparator: { $0 == ":" || $0 == "：" })
        let after = parts.count == 2 ? parts[1].trimmingCharacters(in: .whitespaces) : nil
        let found: (title: String, value: String?, symbol: String)? =
            if Self.expiry.matches(text) {
                ("Plan expires", Self.day(in: text) ?? after, "calendar")
            } else if Self.reset.matches(text) {
                ("Traffic resets", Self.day(in: text) ?? after, "arrow.counterclockwise")
            } else if Self.traffic.matches(text) {
                (
                    Self.left.matches(text) ? "Traffic left" : Self.used.matches(text) ? "Traffic used" : "Traffic",
                    after ?? Self.amount.groups(in: text)?.first, "chart.bar"
                )
            } else if Self.fetched.matches(text) {
                ("List updated", Self.day(in: text) ?? after, "clock")
            } else if let label = parts.first, let day = Self.day(in: text), parts.count == 2 {
                (Subscription.plain(String(label)), day, "calendar")
            } else { nil }
        // Without a value to show, the provider's own words say more.
        if let found, let value = found.value, !value.isEmpty {
            (title, self.value, symbol) = (found.title, value, found.symbol)
        } else {
            (title, value, symbol) = (Subscription.plain(text), nil, found?.symbol ?? "info.circle")
        }
    }

    private static func day(in text: String) -> String? {
        guard let match = date.groups(in: text) else { return nil }
        let calendar = Calendar(identifier: .gregorian)
        let parts = DateComponents(year: Int(match[1]), month: Int(match[2]), day: Int(match[3]), hour: 12)
        guard parts.isValidDate(in: calendar), let day = calendar.date(from: parts) else { return match[0] }
        return day.formatted(date: .long, time: .omitted)
    }
}

private struct Pattern: Sendable {
    private let expression: NSRegularExpression?
    init(_ text: String) { expression = try? NSRegularExpression(pattern: text, options: .caseInsensitive) }
    private func range(_ text: String) -> NSRange { NSRange(text.startIndex..., in: text) }
    func matches(_ text: String) -> Bool { expression?.firstMatch(in: text, range: range(text)) != nil }
    func groups(in text: String) -> [String]? {
        guard let match = expression?.firstMatch(in: text, range: range(text)) else { return nil }
        return (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }
    func removed(from text: String) -> String {
        expression?.stringByReplacingMatches(in: text, range: range(text), withTemplate: "") ?? text
    }
}

extension Subscription {
    /// The name this server has in the provider's file.
    func original(_ id: String) -> String { String(id.dropFirst(prefix.count)) }

    /// Without the provider's emoji flags. Span draws its own beside the name.
    static func plain(_ name: String) -> String {
        let text = name.filter { !$0.unicodeScalars.allSatisfy { (0x1F1E6...0x1F1FF).contains($0.value) } }
            .trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? name : text
    }

    var notes: [PlanNote] {
        guard let noted, !noted.isEmpty else { return [] }
        return (provided ?? []).map { ($0.id, original($0.id)) }.filter { noted.contains($0.1) }
            .map { PlanNote(id: $0.0, text: $0.1) }
    }
    var removedCount: Int {
        guard let removed, !removed.isEmpty else { return 0 }
        return (provided ?? []).map { original($0.id) }.count { removed.contains($0) && noted?.contains($0) != true }
    }

    /// Work out which servers to offer, after a refresh or a change.
    mutating func arrange() {
        let latencies = Dictionary(servers.map { ($0.id, $0.latency) }) { first, _ in first }
        var all = provided ?? servers
        for i in all.indices { if let known = latencies[all[i].id] { all[i].latency = known } }
        provided = all
        let names = all.map { original($0.id) }
        let guesses = Set(names.filter(PlanNote.infer))
        // A profile made only of notes is more likely a wrong guess.
        let inferred = guesses.count == names.count ? [] : guesses
        let notes = Set(names.filter { noteChoices?[$0] ?? inferred.contains($0) })
        noted = notes
        let hidden = notes.union(removed ?? [])
        servers = all.compactMap { server in
            let name = original(server.id)
            guard !hidden.contains(name) else { return nil }
            var shown = server
            shown.city = edits?[name]?.name ?? Self.plain(name)
            shown.original = shown.city == name ? nil : name
            return shown
        }
    }

    /// Take the servers of a newer copy, and keep every choice made about this one.
    mutating func take(_ newer: Subscription) {
        payload = newer.payload
        provided = newer.provided
        updated = newer.updated
        arrange()
    }

    /// Servers the engine leaves out, by the provider's name.
    var hiddenNames: Set<String> {
        let shown = Set(servers.map(\.id))
        return Set((provided ?? []).filter { !shown.contains($0.id) }.map { original($0.id) })
    }
    /// Changed connection details of the servers on offer, by the provider's name.
    var connectionEdits: [String: ServerValues] {
        guard let edits else { return [:] }
        let shown = Set(servers.map { original($0.id) })
        return edits.compactMapValues(\.connection).filter { shown.contains($0.key) && !$0.value.isEmpty }
    }
}

extension Preferences {
    func feed(of server: String) -> Subscription? { feeds.first { server.hasPrefix($0.prefix) } }

    func edit(of id: String) -> ServerEdit? { feed(of: id).flatMap { $0.edits?[$0.original(id)] } }

    func connection(of id: String) -> ServerValues { edit(of: id)?.connection ?? [:] }

    func isEdited(_ id: String) -> Bool { regionOverrides?[id] != nil || edit(of: id) != nil }

    mutating func setRemoved(_ id: String, _ gone: Bool) {
        change(id) { feed, name in
            var removed = feed.removed ?? []
            if gone { removed.insert(name) } else { removed.remove(name) }
            feed.removed = removed.isEmpty ? nil : removed
        }
    }
    mutating func restoreServers(in feed: UUID) {
        guard let i = feeds.firstIndex(where: { $0.id == feed }) else { return }
        feeds[i].removed = nil
        settle(i)
    }
    mutating func setNote(_ id: String, _ note: Bool) {
        change(id) { feed, name in
            feed.noteChoices = (feed.noteChoices ?? [:]).merging([name: note]) { $1 }
            // Coming back as a server means it's wanted.
            if !note { feed.removed?.remove(name) }
        }
    }
    mutating func setEdit(_ edit: ServerEdit, region: String, for id: String) {
        guard let server = servers.first(where: { $0.id == id }) else { return }
        let moved = edit.connection ?? [:] != self.edit(of: id)?.connection ?? [:]
        change(id) { feed, name in
            var edits = feed.edits ?? [:]
            edits[name] = edit.isEmpty ? nil : edit
            feed.edits = edits.isEmpty ? nil : edits
            // The last test was of another address.
            if moved, let i = feed.servers.firstIndex(where: { $0.id == id }) { feed.servers[i].latency = nil }
        }
        setRegion(region == Regions.infer(server.original ?? server.city) ? nil : region, for: id)
    }

    private mutating func change(_ id: String, _ body: (inout Subscription, String) -> Void) {
        guard let i = feeds.firstIndex(where: { id.hasPrefix($0.prefix) }) else { return }
        body(&feeds[i], feeds[i].original(id))
        settle(i)
    }
    private mutating func settle(_ i: Int) {
        feeds[i].arrange()
        pruneServerHistory()
        repairSelection(from: i)
    }
    /// Move on from a server that is no longer offered.
    mutating func repairSelection(from i: Int? = nil) {
        guard let id = preferredID, !servers.contains(where: { $0.id == id }) else { return }
        preferredID = (i.flatMap { feeds[$0].servers.first } ?? servers.first)?.id
    }
}
