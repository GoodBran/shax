import CryptoKit
import Foundation
import Testing

@testable import Shax

@Test func regionInferenceUsesLabelsAndDoesNotGuessAmbiguousRoutes() {
    for (label, expected) in [
        ("JP01 • Premium", "JP"), ("London 2", "GB"), ("🇨🇦 West 01", "CA"), ("日本 03", "JP"),
        ("🇺🇸 香港 04", "HK"), ("高速台湾节点", "TW"), ("美國 10", "US"), ("新加坡 7", "SG"),
        ("SÃO PAULO #09", "BR"), ("Tokyo · Osaka", "JP"), ("US-West", "US"),
        ("Germany • Berlin", "DE"), ("🇺🇸🇯🇵", "ZZ"), ("Singapore via Tokyo", "ZZ"),
        ("BUSINESS", "ZZ"), ("North", "ZZ"), ("Premium 01", "ZZ"), ("IN 2", "ZZ"), ("SS 03", "ZZ"), ("", "ZZ"),
    ] {
        #expect(Regions.infer(label) == expected, "Unexpected region for \(label)")
    }
    #expect(Regions.flag("JP") == "🇯🇵")
    #expect(Regions.flag("ZZ") == "🌐")
    #expect(Regions.codes.contains("HK"))
}

@Test func locationsKeepDistinctServerIDsAndGroupByRegionAcrossFeeds() throws {
    var prefs = samplePrefs()
    let first = prefs.servers[0]
    let same = Server(id: prefs.feeds[1].prefix + first.city, city: first.city, transport: "Trojan", latency: 18)
    let unknown = Server(id: prefs.feeds[1].prefix + "?", city: "Private", transport: "VLESS")
    prefs.feeds[1].servers += [same, unknown]
    let groups = prefs.locations()
    #expect(groups.map(\.id) == ["JP", "HK", "ZZ"])
    #expect(groups.first?.servers == [same, first])
    #expect(prefs.locations(search: "Japan").first?.servers.count == 2)
    #expect(prefs.locations(search: "VLESS").first?.servers == [unknown])
    #expect(prefs.locations(search: "secret-example-key").isEmpty)
    #expect(prefs.selected == first)
    prefs.setRegion("CA", for: same.id)
    #expect(prefs.region(for: same) == "CA")
    #expect(prefs.region(for: first) == "JP")
    #expect(prefs.locations(search: "Canada").first?.servers == [same])
    prefs.setRegion(nil, for: same.id)
    #expect(prefs.locations().first?.servers == [same, first])
    prefs.setRegion("invalid", for: first.id)
    #expect(prefs.region(for: first) == "JP")
}

@Test func oldPreferencesUpgradeAndCorrectionsStayInTheSealedStore() throws {
    let old = try JSONEncoder().encode(samplePrefs())
    #expect(!String(decoding: old, as: UTF8.self).contains("regionOverrides"))
    var prefs = try JSONDecoder().decode(Preferences.self, from: old)
    let selected = try #require(prefs.selected)
    prefs.setRegion("NZ", for: selected.id)
    prefs.toggleFavorite("NZ")
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let vault = Vault(location: root.appending(path: "profiles"), key: SymmetricKey(size: .bits256))
    try vault.write(prefs)
    let bytes = try Data(contentsOf: vault.location)
    #expect(bytes.range(of: Data("regionOverrides".utf8)) == nil)
    var saved = try vault.read()
    #expect(saved.selected == selected)
    #expect(saved.region(for: selected) == "NZ")
    #expect(saved.locations(onlyFavorites: true).map(\.id) == ["NZ"])
    saved.toggleFavorite("NZ")
    #expect(saved.locations(onlyFavorites: true).isEmpty)
    saved.remove(saved.feeds[0].id)
    #expect(saved.regionOverrides?[selected.id] == nil)
    #expect(saved.selected?.city == "Hong Kong")
}

@Test @MainActor func nativeMapIsBundledAndUnknownOrMissingGeometryIsSafe() {
    let size = CGSize(width: 694, height: 286)
    for code in ["JP", "HK", "SG", "US", "GB", "TW", "DE", "FR"] {
        #expect(!Atlas.shared.paths(code, size, true).1.isEmpty, "Missing map for \(code)")
    }
    #expect(Atlas.shared.paths(Regions.unknown, size, true).1.isEmpty)
    #expect(Atlas(url: nil).paths("JP", size, true).1.isEmpty)
    #expect(!Atlas.shared.world.isEmpty)
}

@Test @MainActor func mapNavigationAndRecentsRetainTheExactEndpoint() {
    var prefs = samplePrefs()
    let osaka = Server(id: prefs.feeds[0].prefix + "Osaka", city: "Osaka", transport: "Trojan")
    prefs.feeds[0].servers.append(osaka)
    let model = AppModel(settings: prefs)
    model.pick(osaka.id)
    model.browse("JP")
    #expect(model.page == .servers && model.browsingCode == "JP")
    model.back()
    #expect(model.page == .servers && model.browsingCode == nil)
    model.back()
    #expect(model.page == .connection)
    #expect(model.prefs.homeServers(current: model.selected).map(\.city) == ["Osaka", "Hong Kong"])
    model.page = .gateway
    model.gatewayStep = .review
    model.back()
    #expect(model.page == .gateway && model.gatewayStep == .access)
    model.page = .settings
    model.goBack()
    #expect(model.gatewayStep == .access)
}
