import CryptoKit
import Foundation
import ShaxKit
import Testing

@testable import Shax

private func feed(_ names: [String], payload: String = "") -> Subscription {
    var feed = Subscription(name: "Plan", url: URL(string: "https://example.com/plan"), payload: Data(payload.utf8))
    feed.provided = names.map { Server(id: feed.prefix + $0, city: $0, transport: "Trojan", latency: 20) }
    feed.arrange()
    return feed
}

@Test func notesAreToldApartFromServers() {
    let notes = [
        "套餐到期日期：2027-06-10", "剩余流量：182.5 GB", "距离下次重置剩余：12 天", "官网：https://example.com", "过期时间：长期有效",
        "Expires: 2027-06-10", "Traffic: 12.5GB | 100GB", "Remaining traffic 20 GB", "Expire Date 2027/01/02", "Telegram @example",
        "🇭🇰 订阅获取时间：2026-12-26 11:48", "Next bill: 2027/01/02",
    ]
    let servers = [
        "Tokyo 01", "香港 01 | 2x 流量", "日本 IEPL 专线", "US 10Gbps", "Singapore 2 TB traffic", "剩余价值", "GB London",
        "Germany 2027", "🇫🇷 Paris 01", "Updated", "台湾 高级 10GB", "HK Unlimited",
    ]
    for name in notes { #expect(PlanNote.infer(name), "\(name)") }
    for name in servers { #expect(!PlanNote.infer(name), "\(name)") }

    func note(_ text: String) -> PlanNote { PlanNote(id: text, text: text) }
    let day = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2027, month: 6, day: 10, hour: 12))!
    #expect(note("套餐到期日期：2027-06-10").title == "Plan expires")
    #expect(note("套餐到期日期：2027-06-10").value == day.formatted(date: .long, time: .omitted))
    #expect(note("剩余流量：182.5 GB").title == "Traffic left" && note("剩余流量：182.5 GB").value == "182.5 GB")
    #expect(note("已用流量：3 GB").title == "Traffic used")
    #expect(note("🇭🇰 订阅获取时间：2026-12-26 11:48").title == "List updated")
    #expect(note("🇭🇰 Next bill: 2027/01/02").title == "Next bill")
    #expect(note("Expires: 2027-13-45").value == "2027-13-45")
    #expect(note("Telegram @example") == note("Telegram @example") && note("Telegram @example").value == nil)
}

@Test func removalsNotesAndEditsSurviveARefreshAndCanBeUndone() throws {
    var prefs = Preferences()
    prefs.feeds = [feed(["套餐到期日期：2027-06-10", "Tokyo", "Paris", "Frankfurt"])]
    let plan = prefs.feeds[0]
    func id(_ name: String) -> String { plan.prefix + name }
    #expect(prefs.servers.map(\.city) == ["Tokyo", "Paris", "Frankfurt"] && plan.notes.count == 1)

    prefs.preferredID = id("Tokyo")
    prefs.setRegion("CA", for: id("Tokyo"))
    prefs.setRemoved(id("Tokyo"), true)
    #expect(prefs.servers.map(\.city) == ["Paris", "Frankfurt"] && prefs.preferredID == id("Paris"))
    prefs.setEdit(ServerEdit(name: "Work", connection: [.port: "8443"]), region: "DE", for: id("Paris"))
    prefs.setNote(id("Frankfurt"), true)
    #expect(prefs.servers.map(\.city) == ["Work"] && prefs.servers[0].latency == nil)
    #expect(prefs.region(for: prefs.servers[0]) == "DE" && prefs.isEdited(id("Paris")))

    // The provider sends the list again, with one more server and a later date.
    var bytes = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
    bytes.feeds[0].provided = ["套餐到期日期：2028-06-10", "Tokyo", "Osaka", "Paris", "Frankfurt"].map {
        Server(id: id($0), city: $0, transport: "Trojan")
    }
    bytes.feeds[0].arrange()
    bytes.pruneServerHistory()
    #expect(bytes.servers.map(\.city) == ["Osaka", "Work"])
    #expect(bytes.feeds[0].notes.count == 2 && bytes.feeds[0].removedCount == 1)
    #expect(bytes.feeds[0].connectionEdits == ["Paris": [.port: "8443"]])

    bytes.restoreServers(in: plan.id)
    bytes.setNote(id("Frankfurt"), false)
    bytes.setEdit(ServerEdit(), region: Regions.infer("Paris"), for: id("Paris"))
    #expect(bytes.servers.map(\.city) == ["Tokyo", "Osaka", "Paris", "Frankfurt"])
    #expect(bytes.region(for: bytes.servers[0]) == "CA" && !bytes.isEdited(id("Paris")))
    #expect(bytes.feeds[0].edits == nil && bytes.feeds[0].removed == nil)

    // A wrong guess for every entry would leave nothing to connect to.
    #expect(feed(["Expires: 2027-06-10"]).servers.count == 1)
}

@Test func renamingKeepsTheMapWhereItWas() {
    var prefs = Preferences()
    prefs.feeds = [feed(["Tokyo 01"])]
    let id = prefs.servers[0].id
    prefs.setEdit(ServerEdit(name: "London office"), region: "JP", for: id)
    #expect(prefs.servers[0].city == "London office" && prefs.region(for: prefs.servers[0]) == "JP")
    #expect(prefs.regionOverrides == nil)
}

@Test func providerFlagsGiveWayToSpansOwn() {
    let plan = feed(["🇨🇳 台湾 01", "Oslo 🇳🇴", "🇯🇵", "⚡️ Fast"])
    #expect(plan.servers.map(\.city) == ["台湾 01", "Oslo", "🇯🇵", "⚡️ Fast"])
    #expect(plan.servers.map { plan.original($0.id) } == ["🇨🇳 台湾 01", "Oslo 🇳🇴", "🇯🇵", "⚡️ Fast"])
    var prefs = Preferences()
    prefs.feeds = [plan]
    // The name still decides, and a flag alone still counts.
    #expect(plan.servers.map(prefs.region) == ["TW", "NO", "JP", Regions.unknown])
    #expect(plan.servers.allSatisfy { !prefs.isEdited($0.id) })
}

@Test func mistakesAreCaughtBeforeSaving() {
    #expect(ServerEdit(connection: [.port: "443"]).mistake == nil)
    for port in ["0", "65536", "abc", "-1"] { #expect(ServerEdit(connection: [.port: port]).mistake != nil) }
    #expect(ServerEdit(connection: [.address: "2001:db8::1"]).mistake == nil)
    #expect(ServerEdit(connection: [.address: "https://example.com"]).mistake != nil)
    #expect(ServerEdit(connection: [.password: "a b/c"]).mistake == nil)
}

@Test func clashDetailsChangeOnlyWhatWasAsked() throws {
    let text = """
        base: &base {type: vmess, tls: true, uuid: abc, network: ws, ws-opts: {path: /live, headers: {Host: a.example}}}
        proxies:
          - {name: "Paris 01", type: trojan, server: fr.example.com, port: 443, password: 0123, udp: true}
          - name: 🇯🇵 Tokyo
            <<: *base
            server: jp.example.com
            port: 8443
        """
    let profile = try Profile(Data(text.utf8))
    #expect(
        profile.values["Paris 01"]
            == [.address: "fr.example.com", .port: "443", .password: "0123", .tlsName: ""])
    #expect(profile.values["🇯🇵 Tokyo"]?[.userID] == "abc" && profile.values["🇯🇵 Tokyo"]?[.tlsName] == "")

    let copy = try #require(
        try profile.replacing(["Paris 01": [.password: "0456"], "🇯🇵 Tokyo": [.address: "new.example.com"], "Gone": [.port: "1"]]))
    #expect(copy.names == ["Paris 01", "🇯🇵 Tokyo"])
    let changed = try Profile(copy.file).values
    #expect(changed["Paris 01"]?[.password] == "0456" && changed["Paris 01"]?[.port] == "443")
    #expect(changed["🇯🇵 Tokyo"]?[.address] == "new.example.com" && changed["🇯🇵 Tokyo"]?[.port] == "8443")
    let file = String(decoding: copy.file, as: UTF8.self)
    #expect(file.contains("/live") && file.contains("a.example") && file.contains("udp: true"))
}

private let vmess = Data(#"{"v":"2","ps":"Osaka","add":"os.example.com","port":443,"id":"b831381d-6324-4d53-ad4f-8cda48b30811","aid":0,"net":"ws","path":"/x","tls":"tls","sni":"s.example"}"#.utf8).base64EncodedString()
private let links = [
    "trojan://p%40ss@fr.example.com:443?sni=a.example&type=ws&path=%2Fx#Paris%2001",
    "trojan://other@fr.example.com:444#Paris%2001",
    "vless://b831381d-6324-4d53-ad4f-8cda48b30811@[2001:db8::1]:443?security=tls&sni=b.example#Berlin",
    "hysteria2://secret@hy.example.com:8443?sni=c.example#Lyon",
    "vmess://" + vmess,
    "ss://" + Base64.url("aes-128-gcm:pass:word") + "@ss.example.com:8388#Rome",
    "ss://" + Data("aes-128-gcm:old@ss2.example.com:8389".utf8).base64EncodedString() + "#Oslo",
    "ssr://" + Base64.url("sr.example.com:9000:origin:aes-256-cfb:plain:\(Base64.url("pw"))/?remarks=\(Base64.url("Seoul 01"))&group=\(Base64.url("g"))"),
].joined(separator: "\n")

@Test func shareLinksKeepEverythingElse() throws {
    let profile = try Profile(Data(Data(links.utf8).base64EncodedString().utf8))
    let values = profile.values
    #expect(Set(values.keys) == ["Paris 01", "Paris 01-01", "Berlin", "Lyon", "Osaka", "Rome", "Oslo", "Seoul 01"])
    #expect(values["Paris 01"] == [.address: "fr.example.com", .port: "443", .password: "p@ss", .tlsName: "a.example"])
    #expect(values["Berlin"]?[.address] == "2001:db8::1" && values["Berlin"]?[.password] == nil)
    #expect(values["Osaka"]?[.port] == "443" && values["Osaka"]?[.tlsName] == "s.example")
    #expect(values["Rome"]?[.password] == "pass:word" && values["Oslo"]?[.address] == "ss2.example.com")
    #expect(values["Seoul 01"] == [.address: "sr.example.com", .port: "9000", .password: "pw"])

    let copy = try #require(try profile.replacing(values.mapValues { _ in [.address: "new.example.com", .port: "1234", .password: "né:w@/"] }))
    let changed = try Profile(copy.file).values
    #expect(copy.names == Set(values.keys) && Set(changed.keys) == copy.names)
    for (name, value) in changed {
        #expect(value[.address] == "new.example.com" && value[.port] == "1234", "\(name)")
        #expect(value[.password] == (values[name]?[.password] == nil ? nil : "né:w@/"), "\(name)")
        #expect(value[.userID] == values[name]?[.userID] && value[.tlsName] == values[name]?[.tlsName], "\(name)")
    }
    #expect(String(decoding: copy.file, as: UTF8.self).contains("path=%2Fx"))
}

@Suite(.serialized, .enabled(if: EngineLocation.binary != nil))
struct EditedServerTests {
    /// The real engine must agree on names, or an edit would leave a server missing.
    @Test func engineLoadsEveryEditedServerUnderItsOwnName() async throws {
        for payload in [Data(links.utf8), Data(clash.utf8)] {
            var feed = try await Importer.parse(Subscription(name: "Edited", payload: payload))
            let names = Set(feed.servers.map(\.city))
            let sent = Set((feed.provided ?? []).map { feed.original($0.id) })
            #expect(sent == Set(try Profile(payload).values.keys))
            var prefs = Preferences()
            feed.edits = Dictionary(uniqueKeysWithValues: names.map { ($0, ServerEdit(connection: [.port: "1234"])) })
            // Every server moves to the second file, so the first is left out.
            feed.arrange()
            prefs.feeds = [feed]
            let engine = Core()
            #expect(Set(try await engine.launch(prefs).map(\.id)) == Set(feed.servers.map(\.id)))
            await engine.stop()
        }
    }

    @Test func engineLeavesOutNotesAndRemovedServers() async throws {
        var feed = try await Importer.parse(Subscription(name: "Awkward", payload: Data(clash.utf8)))
        #expect(feed.notes.count == 1 && feed.servers.count == 3)
        feed.removed = ["US (1) [a].b`c|d"]
        feed.edits = ["Paris 01": ServerEdit(name: "Office", connection: [.port: "99"])]
        feed.arrange()
        var prefs = Preferences()
        prefs.feeds = [feed]
        let engine = Core()
        let loaded = try await engine.launch(prefs).map { feed.original($0.id) }
        #expect(Set(loaded) == ["Tokyo", "Paris 01"])
        // A refresh still sees everything the provider sends.
        #expect(try await Importer.parse(feed).provided?.count == 4)
        await engine.stop()
    }

    @Test func trafficGoesToTheEditedAddress() async throws {
        let old = try FixtureServer(marker: "old"), new = try FixtureServer(marker: "new")
        defer {
            old.stop()
            new.stop()
        }
        let text = "proxies:\n  - {name: One, type: http, server: 127.0.0.1, port: \(old.port)}"
        var feed = try await Importer.parse(Subscription(name: "Moved", payload: Data(text.utf8)))
        for (port, marker) in [(nil, "old"), (String(new.port), "new")] {
            feed.edits = port.map { ["One": ServerEdit(connection: [.port: $0])] }
            feed.arrange()
            var prefs = Preferences()
            prefs.feeds = [feed]
            let engine = Core()
            _ = try await engine.launch(prefs)
            try await engine.select(feed.servers[0].id)
            let local = try freePort()
            try await engine.listen(port: local)
            #expect(try requestVia(local, url: "http://moved.example/") == marker)
            await engine.stop()
        }
    }
}

private let clash = """
    proxies:
      - {name: "套餐到期日期：2027-06-10", type: trojan, server: 127.0.0.1, port: 1, password: x}
      - {name: "US (1) [a].b`c|d", type: trojan, server: 127.0.0.1, port: 2, password: x}
      - {name: "Paris 01", type: trojan, server: 127.0.0.1, port: 3, password: x}
      - {name: "Tokyo", type: trojan, server: 127.0.0.1, port: 4, password: x}
    """

@Test @MainActor func olderProfilesMoveNotesOutAndPickARealServer() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let vault = Vault(location: folder.appending(path: "v1.sealed"), key: .init(size: .bits256))
    var old = Preferences()
    var plan = Subscription(name: "Plan", payload: Data())
    plan.servers = ["套餐到期日期：2027-06-10", "Tokyo"].map { Server(id: plan.prefix + $0, city: $0, transport: "Trojan") }
    old.feeds = [plan]
    old.preferredID = plan.servers[0].id
    try vault.write(old)

    let model = AppModel(vault: vault)
    #expect(model.selected?.city == "Tokyo" && model.servers.count == 1)
    #expect(model.prefs.feeds[0].notes.map(\.title) == ["Plan expires"])

    model.page = .settings
    model.page = .subscriptions
    model.openFeed = plan.id
    model.page = .rules
    model.goBack()
    #expect(model.openFeed == plan.id)
    model.back()
    #expect(model.openFeed == nil && model.page == .subscriptions)
    model.openFeed = plan.id
    model.page = .connection
    model.page = .subscriptions
    #expect(model.openFeed == nil)
}

@Test @MainActor func theServerInUseCanBeChangedAndRemoved() throws {
    let model = AppModel.demo()
    defer { model.shutdown() }
    let current = try #require(model.selected?.id)
    let other = try #require(model.servers.last?.id)
    let count = model.servers.count
    model.save(ServerEdit(name: "Other"), region: "FR", for: current)
    #expect(model.selected?.id == current && model.selected?.city == "Other" && model.prefs.isEdited(current))
    model.removeServer(other)
    #expect(model.servers.count == count - 1 && model.selected?.id == current)
    model.removeServer(current)
    #expect(model.servers.count == count - 2 && model.selected != nil && model.selected?.id != current && model.connected)
    model.setConnected(false)
}
