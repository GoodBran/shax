import CryptoKit
import Foundation
import SwiftUI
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
    #expect(model.otherServers.map(\.city) == ["Hong Kong"])
    model.page = .gateway
    model.gatewayStep = .review
    model.back()
    #expect(model.page == .gateway && model.gatewayStep == .access)
    model.page = .settings
    model.goBack()
    #expect(model.gatewayStep == .access)
}

@Test @MainActor func choosingALocationNeverMovesTheOthers() throws {
    var prefs = samplePrefs()
    let feed = prefs.feeds[0]
    prefs.feeds = [feed]
    prefs.feeds[0].servers = ["Tokyo", "Osaka", "Singapore", "Hong Kong", "Paris"].map {
        Server(id: feed.prefix + $0, city: $0, transport: "Trojan")
    }
    prefs.preferredID = prefs.servers[0].id
    let model = AppModel(settings: prefs)
    var home: [String] { model.otherServers.map(\.city) }
    func pick(_ city: String) throws { model.pick(try #require(model.servers.first { $0.city == city }).id) }

    // The map shows the current location, so the list only holds the others.
    #expect(home == ["Singapore", "Hong Kong", "Paris"])
    // A choice swaps with the current location, and the rest stay put.
    try pick("Hong Kong")
    #expect(home == ["Singapore", "Tokyo", "Paris"])
    try pick("Paris")
    #expect(home == ["Singapore", "Tokyo", "Hong Kong"])
    try pick("Tokyo")
    #expect(home == ["Singapore", "Paris", "Hong Kong"])
    // Another server in the current location changes nothing.
    try pick("Osaka")
    #expect(home == ["Singapore", "Paris", "Hong Kong"])
    // History only holds three servers and two are in Japan. It leads back to the latest one.
    try pick("Singapore")
    #expect(home == ["Osaka", "Paris", "Hong Kong"])

    let saved = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(model.prefs))
    #expect(saved.otherServers(current: saved.selected).map(\.city) == home)
}

/// Packaging/coasts.py picks these places. Check what a person sees of each one.
@Test @MainActor func smallPlacesHaveDetailedCoastsInEveryWindow() throws {
    func lines(_ path: Path) -> [(CGPoint, CGPoint)] {
        var result = [(CGPoint, CGPoint)]()
        var last = CGPoint.zero
        path.forEach { element in
            switch element {
            case .move(let point): last = point
            case .line(let point):
                result.append((last, point))
                last = point
            default: break
            }
        }
        return result
    }
    let atlas = Atlas.shared
    #expect(Set(["SG", "HK", "MO", "MT", "LU", "BH", "LI", "IM"]).isSubset(of: atlas.detailedPlaces))
    let world = Atlas(url: Bundle.shaxArtwork.url(forResource: "World", withExtension: "geojson"))
    // Menu panel, smallest window, and a full-screen ultrawide display.
    for size in [CGSize(width: 85, height: 60), .init(width: 694, height: 384), .init(width: 3440, height: 1150)] {
        let frame = CGRect(origin: .zero, size: size)
        for code in atlas.detailedPlaces.sorted() {
            let (land, selection, _) = atlas.paths(code, size, size.width > 100)
            let old = world.paths(code, size, size.width > 100).1
            #expect(lines(selection).count >= lines(old).count, "\(code)")
            #expect(frame.contains(selection.boundingRect), "\(code)")
            // Remote islands must not shrink the place itself.
            #expect(selection.boundingRect.width > old.boundingRect.width * 0.8, "\(code)")
            // The coast is cut off beyond the view. No cut may show inside it as a straight edge.
            // Real borders can be straight too, but only a cut lies on the outer edge of the data.
            let edge = land.boundingRect
            func isCut(_ a: CGPoint, _ b: CGPoint) -> Bool {
                let left = min(abs(a.x - edge.minX), abs(a.x - edge.maxX))
                let top = min(abs(a.y - edge.minY), abs(a.y - edge.maxY))
                return (a.x == b.x && left < 0.01) || (a.y == b.y && top < 0.01)
            }
            for (a, b) in lines(land) where isCut(a, b) {
                let cut = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
                let visible = cut.insetBy(dx: -0.01, dy: -0.01).intersection(frame)
                #expect(visible.isNull || max(visible.width, visible.height) < size.height / 10, "\(code) \(size)")
            }
        }
    }
}

@Test @MainActor func everyRegionHasAFlag() {
    // These share a neighbor's flag or have none of their own, so they show their letters.
    let without = Set(Regions.codes.filter { Flag.image($0) == nil })
    #expect(without.isSubset(of: ["AC", "CQ", "EA", "EZ", "QO", "TA"]), "\(without.sorted())")
    #expect(Flag.image("TW")?.size == NSSize(width: 640, height: 480))
}
