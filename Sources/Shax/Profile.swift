import Foundation
import ShaxKit
import Yams

/// The parts of a server that people can read and change.
enum ServerField: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case address, port, userID, password, tlsName
}
typealias ServerValues = [ServerField: String]

/// A provider's own text, read for one purpose: to show a server's connection details and change them.
///
/// Everything Span doesn't show stays exactly as the provider wrote it.
enum Profile {
    case clash([String: Node.Mapping])
    case links([String: String])

    init(_ data: Data) throws {
        guard let text = String(data: data, encoding: .utf8) else { throw Self.unreadable }
        if let root = try? Yams.compose(yaml: text)?.mapping, let list = root["proxies"]?.sequence {
            var entries = [String: Node.Mapping]()
            for case .mapping(let raw) in list {
                let entry = Self.flattened(raw)
                if let name = entry["name"]?.scalar?.string, entries[name] == nil { entries[name] = entry }
            }
            self = .clash(entries)
            return
        }
        var links = [String: String]()
        var repeats = [String: Int]()
        for part in (Base64.text(text) ?? text).split(whereSeparator: \.isNewline) {
            let line = part.trimmingCharacters(in: .whitespaces)
            guard let base = ShareLink(line)?.name else { continue }
            // Mihomo numbers repeated names, so follow it to find the same server.
            let count = repeats[base, default: 0]
            repeats[base] = count + 1
            links[count == 0 ? base : base + String(format: "-%02d", count)] = line
        }
        self = .links(links)
    }

    static let unreadable = Problem("Span can’t read this server’s connection details.")

    /// Every server's details by the provider's name.
    var values: [String: ServerValues] {
        switch self {
        case .clash(let entries): entries.mapValues(Self.values)
        case .links(let links): links.compactMapValues { ShareLink($0)?.values }
        }
    }

    /// A provider file holding only the changed servers, and which ones it has.
    func replacing(_ changes: [String: ServerValues]) throws -> (file: Data, names: Set<String>)? {
        var names = Set<String>()
        let file: String
        switch self {
        case .clash(let entries):
            var list = [Node]()
            for (name, change) in changes.sorted(by: { $0.key < $1.key }) {
                guard var entry = entries[name] else { continue }
                let keys = Self.keys(entry)
                for (field, value) in change {
                    guard let key = keys[field] else { continue }
                    // Quoted, so a password such as 0123 stays text.
                    entry[Node(key)] =
                        field == .port
                        ? Node(value) : Node.scalar(.init(value, Tag(.str), .doubleQuoted))
                }
                list.append(.mapping(entry))
                names.insert(name)
            }
            file = try Yams.serialize(node: Node([(Node("proxies"), Node(list))]), width: -1, allowUnicode: true)
        case .links(let links):
            var lines = [String]()
            for (name, change) in changes.sorted(by: { $0.key < $1.key }) {
                guard let line = links[name], var link = ShareLink(line) else { continue }
                link.name = name
                link.values.merge(change.filter { link.values[$0.key] != nil }) { $1 }
                lines.append(link.text)
                names.insert(name)
            }
            file = lines.joined(separator: "\n") + "\n"
        }
        return names.isEmpty ? nil : (Data(file.utf8), names)
    }

    /// Bring in keys shared through a YAML merge (`<<`). The entry's own keys win.
    private static func flattened(_ entry: Node.Mapping) -> Node.Mapping {
        guard let shared = entry["<<"] else { return entry }
        let sources = shared.mapping.map { [$0] } ?? shared.sequence?.compactMap(\.mapping) ?? []
        var result = entry
        result["<<"] = nil
        for source in sources {
            for (key, value) in flattened(source) where result[key] == nil { result[key] = value }
        }
        return result
    }

    /// Protocols name the same thing differently.
    private static func keys(_ entry: Node.Mapping) -> [ServerField: String] {
        func first(_ names: String...) -> String? { names.first { entry[$0]?.scalar != nil } }
        var keys = [ServerField: String]()
        keys[.address] = first("server")
        keys[.port] = first("port")
        keys[.userID] = first("uuid", "username")
        keys[.password] = first("password", "psk", "auth-str", "auth_str", "token", "private-key")
        let type = entry["type"]?.scalar?.string.lowercased() ?? ""
        let encrypted =
            entry["tls"]?.bool == true
            || ["trojan", "hysteria", "hysteria2", "tuic", "anytls"].contains(type)
        keys[.tlsName] = first("servername", "sni") ?? (encrypted ? ["vmess", "vless"].contains(type) ? "servername" : "sni" : nil)
        return keys
    }

    private static func values(_ entry: Node.Mapping) -> ServerValues {
        keys(entry).mapValues { entry[$0]?.scalar?.string ?? "" }
    }
}

enum Base64 {
    /// Providers mix the standard and URL alphabets, and often leave out the padding.
    static func text(_ input: some StringProtocol) -> String? {
        var code = String(input.filter { !$0.isWhitespace }.prefix { $0 != "=" })
        code = code.replacing("-", with: "+").replacing("_", with: "/")
        code += String(repeating: "=", count: (4 - code.count % 4) % 4)
        return Data(base64Encoded: code).flatMap { String(data: $0, encoding: .utf8) }
    }
    static func url(_ text: String) -> String {
        Data(text.utf8).base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }
}

/// One share link. Changing a value rewrites that part and keeps the rest.
struct ShareLink {
    private enum Format {
        case address(tail: String)
        case vmess([String: Any])
        case shadowsocks(method: String, tail: String)
        case shadowsocksR(middle: [String], parameters: String)
    }
    private let scheme: String
    private let format: Format
    private var query = [String]()
    var name: String
    var values: ServerValues

    init?(_ line: String) {
        guard let split = line.range(of: "://") else { return nil }
        scheme = line[..<split.lowerBound].lowercased()
        let body = line[split.upperBound...]
        switch scheme {
        case "vmess":
            if let json = Base64.text(body).flatMap({ try? JSONSerialization.jsonObject(with: Data($0.utf8)) }) as? [String: Any] {
                func value(_ key: String) -> String { json[key].map { "\($0)" } ?? "" }
                name = value("ps")
                format = .vmess(json)
                values = [.address: value("add"), .port: value("port"), .userID: value("id")]
                if !value("sni").isEmpty || !["", "none"].contains(value("tls")) { values[.tlsName] = value("sni") }
                return
            }
            fallthrough
        case "trojan", "vless", "hysteria2", "hy2", "tuic", "anytls":
            guard let parts = Self.split(body), let user = parts.user else { return nil }
            name = parts.name
            query = parts.query
            format = .address(tail: parts.path)
            values = [.address: parts.host, .port: parts.port]
            let login = user.split(separator: ":", maxSplits: 1).map { $0.removingPercentEncoding ?? String($0) }
            switch scheme {
            case "vless", "vmess": values[.userID] = login.first
            case "tuic":
                values[.userID] = login.first
                if login.count == 2 { values[.password] = login[1] }
            default: values[.password] = user.removingPercentEncoding ?? user
            }
            let security = Self.parameter("security", in: query)
            if scheme != "vless" && scheme != "vmess" || !["", "none"].contains(security) {
                values[.tlsName] = Self.parameter("sni", in: query)
            }
        case "ss":
            guard let hash = Self.split(body) ?? Self.packed(body) else { return nil }
            guard let user = hash.user else { return nil }
            let plain = user.contains(":") ? user.removingPercentEncoding : Base64.text(user.removingPercentEncoding ?? user)
            guard let login = plain?.split(separator: ":", maxSplits: 1), login.count == 2 else { return nil }
            name = hash.name
            query = hash.query
            format = .shadowsocks(method: String(login[0]), tail: hash.path)
            values = [.address: hash.host, .port: hash.port, .password: String(login[1])]
        case "ssr":
            guard let text = Base64.text(body) else { return nil }
            let halves = text.split(separator: "?", maxSplits: 1).map(String.init)
            let parts = halves[0].trimmingCharacters(in: ["/"]).components(separatedBy: ":")
            guard parts.count >= 6, let password = Base64.text(parts[parts.count - 1]) else { return nil }
            let host = parts.dropLast(5).joined(separator: ":")
            let parameters = halves.count == 2 ? halves[1] : ""
            name = Base64.text(Self.parameter("remarks", in: parameters.components(separatedBy: "&"))) ?? ""
            format = .shadowsocksR(middle: Array(parts.suffix(4).dropLast()), parameters: parameters)
            values = [.address: host, .port: parts[parts.count - 5], .password: password]
        default: return nil
        }
        guard !name.isEmpty else { return nil }
    }

    var text: String {
        let host = values[.address] ?? ""
        let place = (host.contains(":") ? "[\(host)]" : host) + ":" + (values[.port] ?? "")
        let label = "#" + Self.encoded(name)
        switch format {
        case .vmess(var json):
            json["ps"] = name
            json["add"] = host
            json["port"] = values[.port]
            json["id"] = values[.userID]
            if let tls = values[.tlsName] { json["sni"] = tls }
            let data = (try? JSONSerialization.data(withJSONObject: json, options: .sortedKeys)) ?? Data()
            return "vmess://" + data.base64EncodedString()
        case .address(let tail):
            let login = [values[.userID], values[.password]].compactMap { $0 }.map(Self.encoded).joined(separator: ":")
            var items = query
            if let tls = values[.tlsName], tls != Self.parameter("sni", in: query) {
                items = items.filter { !$0.hasPrefix("sni=") }
                if !tls.isEmpty { items.append("sni=" + Self.encoded(tls)) }
            }
            return "\(scheme)://\(login)@\(place)\(tail)" + (items.isEmpty ? "" : "?" + items.joined(separator: "&")) + label
        case .shadowsocks(let method, let tail):
            let login = Base64.url(method + ":" + (values[.password] ?? ""))
            return "ss://\(login)@\(place)\(tail)" + (query.isEmpty ? "" : "?" + query.joined(separator: "&")) + label
        case .shadowsocksR(let middle, let parameters):
            let others = parameters.components(separatedBy: "&").filter { !$0.isEmpty && !$0.hasPrefix("remarks=") }
            let items = (others + ["remarks=" + Base64.url(name)]).joined(separator: "&")
            let main = ([host, values[.port] ?? ""] + middle + [Base64.url(values[.password] ?? "")]).joined(separator: ":")
            return "ssr://" + Base64.url(main + "/?" + items)
        }
    }

    private typealias Parts = (user: String?, host: String, port: String, path: String, query: [String], name: String)

    private static func split(_ body: Substring) -> Parts? {
        let halves = body.split(separator: "#", maxSplits: 1).map(String.init)
        guard let link = halves.first else { return nil }
        let sides = link.split(separator: "?", maxSplits: 1).map(String.init)
        guard let at = sides[0].lastIndex(of: "@") else { return nil }
        let rest = sides[0][sides[0].index(after: at)...]
        let place = rest.prefix { $0 != "/" }
        guard let colon = place.lastIndex(of: ":") else { return nil }
        let host = place[..<colon].trimmingCharacters(in: ["[", "]"])
        guard !host.isEmpty else { return nil }
        return (
            String(sides[0][..<at]), host, String(place[place.index(after: colon)...]), String(rest[place.endIndex...]),
            sides.count == 2 ? sides[1].components(separatedBy: "&") : [],
            halves.count == 2 ? halves[1].removingPercentEncoding ?? halves[1] : ""
        )
    }

    /// The older Shadowsocks form hides the address inside the code as well.
    private static func packed(_ body: Substring) -> Parts? {
        let halves = body.split(separator: "#", maxSplits: 1).map(String.init)
        guard let code = halves.first, let text = Base64.text(code), let parts = split(text[...]) else { return nil }
        return (parts.user, parts.host, parts.port, "", [], halves.count == 2 ? halves[1].removingPercentEncoding ?? halves[1] : "")
    }

    private static func parameter(_ key: String, in query: [String]) -> String {
        guard let item = query.first(where: { $0.hasPrefix(key + "=") }) else { return "" }
        let value = String(item.dropFirst(key.count + 1))
        return value.removingPercentEncoding ?? value
    }
    private static func encoded(_ text: String) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: plain) ?? text
    }
}
