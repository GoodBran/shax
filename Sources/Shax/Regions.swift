import Foundation

/// Display metadata only. A provider label is never treated as a verified exit address.
enum Regions {
    static let unknown = "ZZ"
    private static let english = Locale(identifier: "en")
    static let codes = Locale.Region.isoRegions.map(\.identifier).filter {
        $0.count == 2 && $0 != unknown && $0.utf8.allSatisfy { (65...90).contains($0) }
    }.sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }

    static func name(_ code: String) -> String {
        guard code != unknown else { return "Unassigned" }
        return Locale.current.localizedString(forRegionCode: code) ?? english.localizedString(forRegionCode: code)
            ?? code
    }
    static func flag(_ code: String) -> String {
        guard code != unknown else { return "🌐" }
        return code.unicodeScalars.compactMap { UnicodeScalar(127397 + $0.value).map(String.init) }.joined()
    }

    private static let aliases = [
        "JP": ["Tokyo", "Osaka", "Nagoya", "Yokohama", "东京", "東京", "大阪"],
        "HK": ["Hong Kong", "Hongkong", "香港"], "MO": ["Macau", "Macao", "澳門", "澳门"],
        "TW": ["Taipei", "Taichung", "台北", "臺北", "台湾", "台灣", "臺灣"],
        "KR": ["Seoul", "首尔", "首爾", "韩国", "韓國"], "SG": ["Singapore", "狮城", "獅城"],
        "US": [
            "USA", "United States", "Los Angeles", "New York", "San Jose", "San Francisco", "Seattle", "Chicago",
            "Dallas", "Miami", "Portland", "Las Vegas", "硅谷", "洛杉矶", "洛杉磯", "纽约", "紐約", "西雅图", "旧金山",
        ],
        "GB": ["UK", "London", "Manchester", "伦敦", "倫敦"], "CA": ["Toronto", "Vancouver", "Montreal"],
        "DE": ["Frankfurt", "Berlin", "Munich", "法兰克福"], "FR": ["Paris", "巴黎"],
        "NL": ["Amsterdam", "阿姆斯特丹"], "CH": ["Zurich"], "SE": ["Stockholm"],
        "AU": ["Sydney", "Melbourne", "Brisbane", "悉尼", "澳大利亚", "澳洲"], "NZ": ["Auckland"],
        "IN": ["Mumbai", "Delhi", "Bangalore"], "ID": ["Jakarta"], "TH": ["Bangkok", "曼谷"],
        "MY": ["Kuala Lumpur", "吉隆坡"], "PH": ["Manila"], "VN": ["Hanoi", "Ho Chi Minh City"],
        "IT": ["Milan", "Rome"], "ES": ["Madrid", "Barcelona"], "BR": ["Sao Paulo"], "AE": ["Dubai"],
        "TR": ["Turkey", "Istanbul"], "RU": ["Moscow", "莫斯科"],
        "CN": ["Shanghai", "Guangzhou", "Beijing", "Shenzhen", "上海", "广州", "北京", "深圳"],
    ]

    private static func words(_ text: String) -> [String] {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: english)
            .split { !$0.isLetter }.map(String.init)
    }
    private struct Index {
        var names = [String: String]()
        var eastern = [Character: [(String, String)]]()
        var flags = [Character: String]()
        var maxWords = 1
        init() {
            let locales = [english, Locale.current, Locale(identifier: "zh_Hans"), Locale(identifier: "zh_Hant")]
            for code in codes {
                flags[Character(flag(code))] = code
                let namesForCode =
                    (aliases[code] ?? []) + locales.compactMap { $0.localizedString(forRegionCode: code) }
                for name in Set(namesForCode) {
                    let parts = words(name)
                    guard let start = parts.first?.first else { continue }
                    if !start.isASCII {
                        eastern[start, default: []].append((parts.joined(), code))
                    } else {
                        let key = parts.joined(separator: " ")
                        if key.count < 3 && key != "uk" { continue }
                        names[key] = (names[key] ?? code) == code ? code : unknown
                        maxWords = max(maxWords, parts.count)
                    }
                }
            }
        }
    }
    private static let index = Index()
    private static let acceptedCodes = Set(codes).subtracting([
        "IN", "NO", "TO", "AS", "AT", "BE", "BY", "IS", "MY", "IT", "DO", "ME", "SO", "ID", "AM", "AD", "OR", "TV",
        "AI", "PM", "SS", "IP",
    ])
    static func infer(_ label: String) -> String {
        let parts = words(label)
        var matches = Set<String>()
        var i = 0
        // Longest match first so "South Africa" and "Equatorial Guinea" remain single labels.
        while i < parts.count {
            var length = min(parts.count - i, index.maxWords)
            while length > 0 {
                let phrase = parts[i..<(i + length)].joined(separator: " ")
                if let code = index.names[phrase] {
                    matches.insert(code)
                    break
                }
                length -= 1
            }
            if length == 0 {
                var rest = parts[i][...]
                while let first = rest.first {
                    let match = index.eastern[first]?.filter { rest.hasPrefix($0.0) }.max { $0.0.count < $1.0.count }
                    if let (name, code) = match {
                        matches.insert(code)
                        rest = rest.dropFirst(name.count)
                    } else {
                        rest = rest.dropFirst()
                    }
                }
            }
            i += max(1, length)
        }
        // Written names take priority over decorative flags and provider abbreviations.
        if matches.isEmpty {
            for part in label.split(whereSeparator: { !$0.isLetter }) where part.count == 2 {
                let code = String(part)
                if acceptedCodes.contains(code) { matches.insert(code) }
            }
        }
        if matches.isEmpty { matches = Set(label.compactMap { index.flags[$0] }) }
        return matches.count == 1 ? (matches.first ?? unknown) : unknown
    }
}

struct LocationGroup: Identifiable {
    let id: String
    let servers: [Server]
    var name: String { Regions.name(id) }
    var flag: String { Regions.flag(id) }
}

extension Preferences {
    func region(for server: Server) -> String {
        regionOverrides?[server.id] ?? Regions.infer(server.city)
    }
    mutating func setRegion(_ code: String?, for id: String) {
        guard servers.contains(where: { $0.id == id }) else { return }
        if let code, code != Regions.unknown && !Regions.codes.contains(code) { return }
        var overrides = regionOverrides ?? [:]
        overrides[id] = code
        regionOverrides = overrides.isEmpty ? nil : overrides
    }
    mutating func toggleFavorite(_ code: String) {
        var saved = favorites ?? []
        if !saved.insert(code).inserted { saved.remove(code) }
        favorites = saved
    }

    func locations(search: String = "", onlyFavorites: Bool = false) -> [LocationGroup] {
        let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
        var groups = [String: [Server]]()
        var order = [String]()
        for feed in feeds {
            for server in feed.servers {
                let code = region(for: server)
                guard !onlyFavorites || favorites?.contains(code) == true else { continue }
                if !text.isEmpty
                    && ![server.city, server.transport, feed.name, code, Regions.name(code), Regions.flag(code)]
                        .contains(where: { $0.localizedStandardContains(text) })
                {
                    continue
                }
                if groups[code] == nil { order.append(code) }
                groups[code, default: []].append(server)
            }
        }
        return order.map { LocationGroup(id: $0, servers: Subscription.fastestFirst(groups[$0] ?? [])) }
    }

    func homeServers(current: Server?) -> [Server] {
        let all = servers
        var result = [Server]()
        var seen = Set<String>()
        let recent = (recentServerIDs ?? []).compactMap { id in all.first { $0.id == id } }
        for server in [current].compactMap({ $0 }) + recent + all {
            if seen.insert(region(for: server)).inserted { result.append(server) }
            if result.count == 3 { break }
        }
        return result
    }
}
