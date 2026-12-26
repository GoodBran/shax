import CryptoKit
import Foundation
import ShaxKit
import Testing

@testable import Shax

private func set(_ text: String) throws -> RuleSet { try RuleSet(Data(text.utf8)) }
private func text(_ data: Data) -> [String] { String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init) }

@Test func everyCommonListFormatIsRead() throws {
    // Clash YAML, as published for the domain behavior.
    let clash = try set("payload:\r\n  - '+.ads.example'\r\n  - 'exact.example' # note\r\n  - \"*.one.example\"\r\n  - '.below.example'\r\n")
    #expect(Set(text(clash.domains)) == ["+.ads.example", "exact.example", "*.one.example", ".below.example"])
    #expect(clash.count == 4 && clash.skipped == 0)
    // Classical lines, shared by Clash, Surge and Shadowrocket.
    let mixed = try set(
        """
        # NAME: Example
        // comment
        DOMAIN,One.Example
        DOMAIN-SUFFIX,two.example,PROXY
        DOMAIN-KEYWORD,adserv
        IP-CIDR,10.8.0.0/16,no-resolve
        IP-CIDR6,2001:db8::/32
        DST-PORT,6881-6889
        PROCESS-NAME,Telegram
        USER-AGENT,Example*
        URL-REGEX,^https?://ads
        """)
    #expect(text(mixed.domains) == ["one.example", "+.two.example"])
    #expect(text(mixed.others) == ["DOMAIN-KEYWORD,adserv", "DST-PORT,6881-6889"])
    #expect(text(mixed.fixedRanges) == ["10.8.0.0/16"] && text(mixed.ranges) == ["2001:db8::/32"])
    #expect(mixed.count == 6 && mixed.skipped == 3)
    // A plain list means the whole site, as Span's own rules do.
    #expect(text(try set("example.com\nпример.рф\n\nbad domain\n").domains) == ["+.example.com", "+.xn--e1afmkfd.xn--p1ai"])
    #expect(text(try set("1.1.1.1\n10.0.0.0/8\n").ranges) == ["1.1.1.1/32", "10.0.0.0/8"])
    #expect(text(try set("payload: ['+.flow.example', exact.example]").domains) == ["+.flow.example", "exact.example"])
}

@Test func unusableListsSayWhy() {
    let cases: [(String, String)] = [
        ("proxies:\n  - {name: A}\nrules:\n  - MATCH,DIRECT\n", "whole profile"), ("", "no rules"), ("# only notes", "no rules"),
        ("<!DOCTYPE html>\n<html><body>Not found</body></html>", "can’t use any"), ("PROCESS-NAME,Telegram", "can’t use any"),
    ]
    for (text, reason) in cases {
        #expect { try set(text) } throws: { ($0 as? Problem)?.message.contains(reason) == true }
    }
    #expect { try RuleSet(Data([0x28, 0xB5, 0x2F, 0xFD, 0])) } throws: { ($0 as? Problem)?.message.contains("MRS") == true }
}

@Test func providerRulesKeepTheirOrderAndMeaning() {
    let rules = ProviderRules(
        Data(
            """
            proxies: [{name: Tokyo, type: trojan, server: 127.0.0.1, port: 1, password: x}]
            proxy-groups:
              - {name: Pick, type: select, proxies: [Tokyo, DIRECT]}
              - {name: Home, type: select, proxies: [Local, Pick]}
              - {name: Local, type: select, proxies: [DIRECT]}
              - {name: Ads, type: select, proxies: [REJECT, Pick]}
            rules:
              - DOMAIN-SUFFIX,home.example,Home
              - DOMAIN-KEYWORD,ads,Ads
              - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
              - DOMAIN,one.example,Pick
              - GEOIP,CN,DIRECT
              - RULE-SET,other,Pick
              - MATCH,Pick
            """.utf8))
    #expect(
        rules.lines == [
            "DOMAIN-SUFFIX,home.example,DIRECT", "DOMAIN-KEYWORD,ads,REJECT", "IP-CIDR,10.0.0.0/8,DIRECT,no-resolve",
            "DOMAIN,one.example,Shax",
        ])
    #expect(rules.skipped == 2 && !rules.hasRanges)
    #expect(rules.match("a.home.example")?.destination == .direct && rules.match("other.example") == nil)
    #expect(ProviderRules(Data("trojan://x@127.0.0.1:1#A".utf8)).entries.isEmpty)
}

@Test @MainActor func listsAreSavedOrderedCheckedAndRemoved() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let vault = Vault(location: folder.appending(path: "profiles"), key: SymmetricKey(size: .bits256))
    let model = AppModel(vault: vault)
    func add(_ name: String, _ body: String, _ destination: Destination, url: String? = nil) throws -> UUID {
        var list = RuleList(name: name, url: url.flatMap(URL.init(string:)), destination: destination)
        let contents = try set(body)
        list.describe(contents)
        try model.addList(list, contents)
        return list.id
    }
    let ranges = try add("Ranges", "10.0.0.0/8", .direct)
    let ads = try add("Ads", "ads.example\nboth.example", .block, url: "https://example.com/ads.txt")
    let sites = try add("Sites", "both.example\nsites.example", .direct)
    // Names go before IP ranges, which would need a lookup first.
    #expect(model.prefs.ruleLists?.map(\.id) == [ads, sites, ranges])
    model.prefs.rules = [Rule(domain: "ok.ads.example", destination: .proxy)]
    #expect(await model.route(for: "ok.ads.example") == .init(destination: .proxy, source: .rule("ok.ads.example")))
    #expect(await model.route(for: "x.ads.example") == .init(destination: .block, source: .list("Ads")))
    #expect(await model.route(for: "both.example").source == .list("Ads"))
    #expect(await model.route(for: "other.example") == .init(destination: .proxy, source: .fallback, maybeByAddress: true))
    model.moveList(sites, by: -1)
    #expect(await model.route(for: "both.example").source == .list("Sites"))
    model.updateList(sites) { $0.on = false }
    #expect(await model.route(for: "sites.example").source == .fallback)

    // A failed update keeps the earlier list. A good one replaces it, and Check a Domain follows.
    model.refreshLists([ads], scheduled: true) { _, _ in throw Problem("Offline") }
    while !model.refreshingLists.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
    #expect(model.listFailures == [ads] && model.problem == nil)
    #expect(await model.route(for: "ads.example").source == .list("Ads"))
    model.refreshLists([ads]) { _, _ in Data("new.example".utf8) }
    while !model.refreshingLists.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
    #expect(model.listFailures.isEmpty && model.prefs.ruleLists?.first { $0.id == ads }?.count == 1)
    #expect(await model.route(for: "ads.example").source == .fallback)
    #expect(await model.route(for: "new.example").source == .list("Ads"))

    let reopened = AppModel(vault: vault)
    #expect(reopened.prefs.ruleLists == model.prefs.ruleLists)
    #expect(await reopened.route(for: "new.example").source == .list("Ads"))
    func files() throws -> Int {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("rules-") }.count
    }
    #expect(try files() == 3)
    for id in [ads, sites, ranges] { model.removeList(id) }
    #expect(try files() == 0 && model.prefs.ruleLists == nil)
}

@Test func largeListsStayQuick() throws {
    let big = Data(("payload:\n" + (0..<250_000).map { "  - '+.site\($0).example'" }.joined(separator: "\n")).utf8)
    let clock = ContinuousClock()
    var contents: RuleSet?
    let read = try clock.measure { contents = try RuleSet(big) }
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let vault = Vault(location: folder.appending(path: "p"), key: SymmetricKey(size: .bits256)), id = UUID()
    let sets = try #require(contents)
    let save = try clock.measure { try vault.writeList(sets, id) }
    var again: RuleSet?
    let open = try clock.measure { again = try vault.readList(id) }
    var index: RuleIndex?
    let build = clock.measure { index = RuleIndex(sets) }
    print("250,000 rules: read \(read), save \(save), open \(open), index \(build)")
    #expect(again == sets && index?.covers("a.site249999.example") == true && index?.covers("nosite1.example") == false)
}

@Suite(.serialized, .enabled(if: EngineLocation.binary != nil))
struct ListRoutingTests {
    /// Span's own answers must match what the engine really does.
    @Test @MainActor func checkADomainAgreesWithTheEngine() async throws {
        let server = try FixtureServer(marker: "proxied")
        defer { server.stop() }
        let profile = """
            proxies: [{name: One, type: http, server: 127.0.0.1, port: \(server.port)}]
            rules:
              - DOMAIN-SUFFIX,provider.example,REJECT
              - DOMAIN-KEYWORD,tracker,REJECT
              - MATCH,One
            """
        let model = AppModel()
        var feed = try await Importer.parse(Subscription(name: "Plan", payload: Data(profile.utf8)))
        feed.name = "Plan"
        model.prefs.feeds = [feed]
        model.prefs.rules = [Rule(domain: "own.suffix.example", destination: .proxy)]
        model.useProviderRules(feed.id, true)
        var routing = Routing()
        routing.providers[feed.id] = ProviderRules(feed.payload)
        let bodies = [
            "payload:\n  - '+.suffix.example'\n  - exact.example\n  - '*.star.example'\n  - '.below.example'\n  - 'cdn.*.mid.example'",
            "DOMAIN-KEYWORD,adserv\nDOMAIN-WILDCARD,pre*.wild.example\nDOMAIN,only.example\nIP-CIDR,10.0.0.0/8,no-resolve",
            "plain.example\n192.0.2.0/24",
        ]
        for (i, body) in bodies.enumerated() {
            let contents = try set(body)
            var list = RuleList(name: "List \(i)", destination: .block)
            list.describe(contents)
            try model.addList(list, contents)
            routing.lists[list.id] = contents
        }
        let engine = Core()
        let servers = try await engine.launch(model.prefs, routing: routing)
        try await engine.select(servers[0].id)
        let port = try freePort()
        try await engine.listen(port: port)
        let names = [
            "suffix.example", "a.b.suffix.example", "own.suffix.example", "x.own.suffix.example", "notsuffix.example",
            "exact.example", "a.exact.example", "star.example", "a.star.example", "a.b.star.example", "below.example",
            "a.below.example", "a.b.below.example", "cdn.x.mid.example", "x.mid.example", "myadserver.example",
            "adserv1.example", "prefix.wild.example", "pre.a.wild.example", "wild.example", "only.example", "a.only.example",
            "plain.example", "a.plain.example", "a.provider.example", "tracker1.example", "free.example",
        ]
        var blocked = 0
        for name in names {
            let real = try requestVia(port, url: "http://\(name)/").isEmpty ? Destination.block : .proxy
            #expect(await model.route(for: name).destination == real, "\(name)")
            if real == .block { blocked += 1 }
        }
        #expect(blocked > 10 && blocked < names.count - 5)
        #expect(try requestVia(port, url: "http://192.0.2.9/").isEmpty && requestVia(port, url: "http://10.1.2.3/").isEmpty)
        await engine.stop()
        #expect(!FileManager.default.fileExists(atPath: engine.lifetime.directory.path))
    }

    /// One rule the engine rejects would stop every connection, so try each form at a real provider's size.
    @Test func engineAcceptsEveryProviderRuleForm() async throws {
        let server = try FixtureServer(marker: "proxied")
        defer { server.stop() }
        let many = (0..<9000).map { "  - DOMAIN-SUFFIX,site\($0).example,Pick" }.joined(separator: "\n")
        let profile = """
            proxies: [{name: One, type: http, server: 127.0.0.1, port: \(server.port)}]
            proxy-groups: [{name: Pick, type: select, proxies: [REJECT, One]}]
            rules:
              - DOMAIN,пример.рф,Pick
              - DOMAIN-KEYWORD,AdServ,Pick
              - DOMAIN-WILDCARD,a?.*.wild.example,Pick
              - IP-CIDR,10.0.0.1/8,DIRECT,no-resolve
              - IP-CIDR,8.8.8.8,Pick,no-resolve
              - IP-CIDR6,2001:db8::1/32,Pick,no-resolve
              - DST-PORT,6881-6889,Pick
              - DST-PORT,25,Pick
              - IP-CIDR,300.0.0.0/8,Pick
              - DST-PORT,70000,Pick
              - AND,((DOMAIN,a.example),(NETWORK,UDP)),Pick
            \(many)
              - MATCH,One
            """
        let feed = try await Importer.parse(Subscription(name: "Plan", payload: Data(profile.utf8)))
        let rules = ProviderRules(feed.payload)
        #expect(rules.entries.count == 9008 && rules.skipped == 3)
        var prefs = Preferences()
        prefs.feeds = [feed]
        prefs.providerRules = [feed.id]
        var routing = Routing()
        routing.providers[feed.id] = rules
        let engine = Core()
        let clock = ContinuousClock(), start = clock.now
        let servers = try await engine.launch(prefs, routing: routing)
        print("9,008 provider rules: ready in \(clock.now - start)")
        try await engine.select(servers[0].id)
        let port = try freePort()
        try await engine.listen(port: port)
        for (host, blocked) in [("site8999.example", true), ("myadserv.example", true), ("8.8.8.8", true), ("free.example:6885", true), ("free.example", false)] {
            #expect(try requestVia(port, url: "http://\(host)/").isEmpty == blocked, "\(host)")
        }
        await engine.stop()
    }
}
