import Darwin
import Foundation
import ShaxKit
import Yams

/// A long list of rules that share one route, from a link or a file.
struct RuleList: Identifiable, Codable, Equatable, Sendable {
    enum Unit: String, Codable, Sendable { case domains, ranges, rules }
    var id = UUID()
    var name: String
    var url: URL?
    var destination: Destination
    var on = true
    var refresh: Refresh = .daily
    var updated: Date = .now
    var count = 0
    var unit = Unit.rules
    /// Lines Span can't use, such as rules for apps.
    var skipped = 0

    var host: String { url?.host ?? "Local file" }
    var size: String { Self.size(count, unit) }
    static func size(_ count: Int, _ unit: Unit) -> String {
        let noun =
            switch unit {
            case .domains: count == 1 ? "domain" : "domains"
            case .ranges: count == 1 ? "IP range" : "IP ranges"
            case .rules: count == 1 ? "rule" : "rules"
            }
        return "\(count.formatted()) \(noun)"
    }
    /// Names one of the list's files. The leading s puts it in the engine's cleanup.
    func source(_ part: String) -> String { "sr\(id.uuidString)\(part)" }

    mutating func describe(_ set: RuleSet) {
        count = set.count
        unit = set.domainCount == set.count ? .domains : set.rangeCount == set.count ? .ranges : .rules
        skipped = set.skipped
        updated = .now
    }
}

/// One rule, whichever format it was written in.
enum RuleLine: Equatable, Sendable {
    case exact(String), suffix(String), pattern(String), wildcard(String), keyword(String), port(String)
    case range(String, resolves: Bool)

    /// Clash, Surge and Shadowrocket share this form: `DOMAIN-SUFFIX,example.com`.
    init?(kind: String, value: String, options: ArraySlice<String> = []) {
        let text = value.trimmingCharacters(in: .whitespaces)
        switch kind {
        case "DOMAIN", "HOST":
            guard let name = Self.domain(text) else { return nil }
            self = .exact(name)
        case "DOMAIN-SUFFIX", "HOST-SUFFIX":
            guard let name = Self.domain(text.hasPrefix(".") ? String(text.dropFirst()) : text) else { return nil }
            self = .suffix(name)
        case "DOMAIN-KEYWORD", "HOST-KEYWORD":
            guard !text.isEmpty, text.utf8.allSatisfy(Self.plain) else { return nil }
            self = .keyword(text.lowercased())
        case "DOMAIN-WILDCARD", "HOST-WILDCARD":
            guard !text.isEmpty, text.utf8.allSatisfy({ Self.plain($0) || $0 == 42 || $0 == 63 }) else { return nil }
            self = .wildcard(text.lowercased())
        case "IP-CIDR", "IP-CIDR6", "IP6-CIDR":
            guard let range = Self.range(text) else { return nil }
            let fixed = options.contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == "no-resolve" }
            self = .range(range, resolves: !fixed)
        case "DST-PORT", "DEST-PORT":
            let ends = text.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
            guard (1...2).contains(ends.count), ends.allSatisfy({ (1...65535).contains($0) }), ends[0] <= ends[ends.count - 1]
            else { return nil }
            self = .port(text)
        default: return nil
        }
    }

    func text(_ target: String? = nil) -> String {
        let (kind, value, fixed) =
            switch self {
            case .exact(let name): ("DOMAIN", name, false)
            case .suffix(let name): ("DOMAIN-SUFFIX", name, false)
            case .pattern(let name), .wildcard(let name): ("DOMAIN-WILDCARD", name, false)
            case .keyword(let word): ("DOMAIN-KEYWORD", word, false)
            case .port(let port): ("DST-PORT", port, false)
            case .range(let range, let resolves): (range.contains(":") ? "IP-CIDR6" : "IP-CIDR", range, !resolves)
            }
        return [kind, value, target, fixed ? "no-resolve" : nil].compactMap { $0 }.joined(separator: ",")
    }

    /// Nil when the answer depends on an address or port, not on the name.
    func matches(_ name: String) -> Bool? {
        switch self {
        case .exact(let domain): return name == domain
        case .suffix(let domain): return name == domain || name.hasSuffix("." + domain)
        case .keyword(let word): return name.contains(word)
        case .wildcard(let pattern): return fnmatch(pattern, name, 0) == 0
        case .pattern(let pattern):
            // A leading dot means subdomains only. Each star stands for one part of the name.
            if pattern.hasPrefix(".") { return name.hasSuffix(pattern) && name != pattern }
            let want = pattern.split(separator: "."), have = name.split(separator: ".")
            return want.count == have.count && zip(want, have).allSatisfy { $0 == "*" || $0 == $1 }
        case .range, .port: return nil
        }
    }

    private static func plain(_ byte: UInt8) -> Bool {
        switch byte {
        case 97...122, 65...90, 48...57, 45, 46, 95: true
        default: false
        }
    }
    static func domain(_ text: String) -> String? {
        guard !text.isEmpty, text.utf8.count <= 253 else { return nil }
        if text.utf8.allSatisfy(plain) {
            guard text.utf8.first != 46, text.utf8.last != 46 else { return nil }
            return text.lowercased()
        }
        // International names travel in their encoded form.
        guard text.utf8.contains(where: { $0 > 127 }), let host = URLComponents(string: "https://" + text)?.encodedHost,
            host.utf8.allSatisfy(plain)
        else { return nil }
        return host.lowercased()
    }
    static func range(_ text: String) -> String? {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard (1...2).contains(parts.count) else { return nil }
        var space = in6_addr()
        let bits = inet_pton(AF_INET, parts[0], &space) == 1 ? 32 : inet_pton(AF_INET6, parts[0], &space) == 1 ? 128 : 0
        guard bits > 0, let length = parts.count == 1 ? bits : Int(parts[1]), (0...bits).contains(length) else { return nil }
        return "\(parts[0])/\(length)"
    }
}

/// A list sorted into the forms Mihomo searches quickly. Each is a text file for the engine.
struct RuleSet: Codable, Equatable, Sendable {
    private(set) var domains = Data()
    /// Ranges that also apply to names, once resolved.
    private(set) var ranges = Data()
    private(set) var fixedRanges = Data()
    private(set) var others = Data()
    private(set) var domainCount = 0, rangeCount = 0, otherCount = 0, skipped = 0
    var count: Int { domainCount + rangeCount + otherCount }
    static let limit = 32 * 1024 * 1024

    /// Reads Clash rule lists, Surge and Shadowrocket lists, and plain lists of domains or IP ranges.
    init(_ data: Data) throws {
        guard !data.starts(with: [0x28, 0xB5, 0x2F, 0xFD]) else {
            throw Problem("This is an MRS file, which Span can’t read yet. Use the list’s YAML or text version.")
        }
        var clash = false
        var symbols = false
        var bare = [String]()
        func take(_ text: String) {
            if let comma = text.firstIndex(of: ",") {
                let parts = text[text.index(after: comma)...].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
                let kind = text[..<comma].trimmingCharacters(in: .whitespaces).uppercased()
                if let rule = RuleLine(kind: kind, value: parts[0], options: parts.dropFirst()) { add(rule) } else { skipped += 1 }
            } else if text.hasPrefix("+.") || text.hasPrefix(".") {
                symbols = true
                // In a Clash list a single dot leaves out the domain itself. Surge includes it.
                if let name = RuleLine.domain(String(text.drop { $0 == "+" || $0 == "." })) {
                    add(clash && text.hasPrefix(".") ? .pattern("." + name) : .suffix(name))
                } else { skipped += 1 }
            } else if text.contains("*") {
                symbols = true
                if let rule = RuleLine(kind: "DOMAIN-WILDCARD", value: text), case .wildcard(let name) = rule {
                    let whole = name.split(separator: ".").allSatisfy { $0 == "*" || !$0.contains("*") }
                    add(whole && !name.contains("?") ? .pattern(name) : .wildcard(name))
                } else { skipped += 1 }
            } else if let range = RuleLine.range(text) {
                add(.range(range, resolves: true))
            } else if let name = RuleLine.domain(text) {
                bare.append(name)
            } else { skipped += 1 }
        }
        try data.withUnsafeBytes { bytes in
            for line in bytes.split(whereSeparator: { $0 == 10 || $0 == 13 }) {
                if line.starts(with: "payload:".utf8), line.dropFirst(8).allSatisfy({ $0 == 32 || $0 == 9 }) {
                    clash = true
                    continue
                }
                // A whole profile gives each rule its own route, so it can't be one list.
                if line.starts(with: "rules:".utf8) || line.starts(with: "proxies:".utf8) {
                    throw Problem("This is a whole profile. Add it under Subscriptions, then turn on its rules here.")
                }
                let text = Self.entry(line)
                if !text.isEmpty { take(text) }
            }
        }
        if count == 0, bare.isEmpty, data.count < 1 << 20,
            let list = try? Yams.compose(yaml: String(decoding: data, as: UTF8.self))?.mapping?["payload"]?.sequence
        {
            (clash, skipped) = (true, 0)
            for text in list.compactMap(\.scalar?.string) { take(text) }
        }
        // Clash means only that exact name. A plain list has no way to say more, so it includes subdomains,
        // as Span's own rules do.
        let exact = clash || symbols
        for name in bare { add(exact ? .exact(name) : .suffix(name)) }
        guard count > 0 else {
            throw Problem(
                skipped > 0
                    ? "Span can’t use any of the rules in this list. It reads domains, keywords, IP ranges and ports."
                    : "This list has no rules in it.")
        }
    }

    /// The text of a line, without the marks around it.
    private static func entry(_ raw: Slice<UnsafeRawBufferPointer>) -> String {
        func space(_ byte: UInt8) -> Bool { byte == 32 || byte == 9 }
        var line = raw
        func trim() {
            line = line.drop(while: space)
            while let last = line.last, space(last) { line = line.dropLast() }
        }
        trim()
        if line.first == 45, line.dropFirst().first.map(space) == true {
            line = line.dropFirst()
            trim()
        }
        guard let first = line.first, first != 35, first != 59, !line.starts(with: "//".utf8) else { return "" }
        if first == 39 || first == 34 {
            line = line.dropFirst().prefix { $0 != first }
        } else if let mark = line.indices.dropFirst().first(where: {
            space(line[$0 - 1]) && (line[$0] == 35 || line[$0] == 47)
        }) {
            line = line[..<mark]
            trim()
        }
        return String(decoding: line, as: UTF8.self)
    }

    private mutating func add(_ rule: RuleLine) {
        func write(_ text: String, to data: inout Data) {
            data.append(contentsOf: text.utf8)
            data.append(10)
        }
        switch rule {
        case .exact(let name), .pattern(let name):
            write(name, to: &domains)
            domainCount += 1
        case .suffix(let name):
            write("+." + name, to: &domains)
            domainCount += 1
        case .range(let range, let resolves):
            if resolves { write(range, to: &ranges) } else { write(range, to: &fixedRanges) }
            rangeCount += 1
        case .keyword, .wildcard, .port:
            write(rule.text(), to: &others)
            otherCount += 1
        }
    }

    /// The files this list needs, and how Mihomo should read and apply each.
    var parts: [(suffix: String, behavior: String, data: Data, fixed: Bool)] {
        [
            ("d", "domain", domains, false), ("k", "classical", others, false),
            ("f", "ipcidr", fixedRanges, true), ("i", "ipcidr", ranges, false),
        ].filter { !$0.2.isEmpty }
    }
}

/// The contents behind the lists and provider rules in use.
struct Routing: Sendable {
    var lists = [UUID: RuleSet]()
    var providers = [UUID: ProviderRules]()
}

/// Answers whether a list covers a name, without asking the engine or the network.
struct RuleIndex: Sendable {
    private var exact = Set<String>()
    private var suffixes = Set<String>()
    private var others = [RuleLine]()
    /// Whether an address could still match after the name doesn't.
    let hasRanges: Bool

    init(_ set: RuleSet) {
        hasRanges = !set.ranges.isEmpty
        for line in String(decoding: set.domains, as: UTF8.self).split(separator: "\n") {
            if line.hasPrefix("+.") {
                suffixes.insert(String(line.dropFirst(2)))
            } else if line.contains("*") || line.hasPrefix(".") {
                others.append(.pattern(String(line)))
            } else {
                exact.insert(String(line))
            }
        }
        for line in String(decoding: set.others, as: UTF8.self).split(separator: "\n") {
            let parts = line.split(separator: ",").map(String.init)
            if parts.count == 2, let rule = RuleLine(kind: parts[0], value: parts[1]) { others.append(rule) }
        }
    }

    func covers(_ name: String) -> Bool {
        if exact.contains(name) { return true }
        var rest = name[...]
        while true {
            if suffixes.contains(String(rest)) { return true }
            guard let dot = rest.firstIndex(of: ".") else { break }
            rest = rest[rest.index(after: dot)...]
        }
        return others.contains { $0.matches(name) == true }
    }
}

/// The routing rules inside a subscription, in the provider's order.
struct ProviderRules: Equatable, Sendable {
    struct Entry: Equatable, Sendable { let rule: RuleLine, destination: Destination }
    private(set) var entries = [Entry]()
    private(set) var skipped = 0

    init(_ data: Data) {
        guard let text = String(data: data, encoding: .utf8), let root = try? Yams.compose(yaml: text)?.mapping,
            let rules = root["rules"]?.sequence
        else { return }
        // Providers send rules to groups. A group's first choice says what it's for.
        var firsts = [String: String]()
        for group in root["proxy-groups"]?.sequence?.compactMap(\.mapping) ?? [] {
            if let name = group["name"]?.scalar?.string, let first = group["proxies"]?.sequence?.first?.scalar?.string {
                firsts[name] = first
            }
        }
        func destination(_ target: String) -> Destination {
            var name = target
            for _ in 0..<8 {
                switch name.uppercased() {
                case "DIRECT": return .direct
                case "REJECT", "REJECT-DROP": return .block
                default:
                    guard let next = firsts[name] else { return .proxy }
                    name = next
                }
            }
            return .proxy
        }
        for line in rules.compactMap(\.scalar?.string) {
            let parts = line.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            // Span's own default route covers whatever is left.
            if ["MATCH", "FINAL"].contains(parts[0].uppercased()) { continue }
            guard parts.count >= 3, let rule = RuleLine(kind: parts[0].uppercased(), value: parts[1], options: parts[3...])
            else {
                skipped += 1
                continue
            }
            entries.append(Entry(rule: rule, destination: destination(parts[2])))
        }
    }

    var lines: [String] { entries.map { $0.rule.text($0.destination.target) } }
    func match(_ name: String) -> Entry? { entries.first { $0.rule.matches(name) == true } }
    var hasRanges: Bool {
        entries.contains { if case .range(_, resolves: true) = $0.rule { true } else { false } }
    }
}
