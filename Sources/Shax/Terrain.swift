import Foundation
import SwiftUI

// Natural Earth map units. No network requests or device coordinates are needed.
private struct Ring {
    let points: [CGPoint]
    let bounds: CGRect
    init(_ pts: [CGPoint]) {
        points = pts
        var box = CGRect.null
        for p in pts { box = box.union(CGRect(origin: p, size: .zero)) }
        bounds = box
    }
}

private struct Piece {
    let code: String
    let center: CGPoint
    let rings: [Ring]
}

@MainActor final class Atlas {
    static let shared = Atlas(
        url: Bundle.shaxArtwork.url(forResource: "World", withExtension: "geojson"),
        coasts: Bundle.shaxArtwork.url(forResource: "Coasts", withExtension: "geojson"))
    private var cache: [String: (Path, Path, Path)] = [:]
    private let pieces: [Piece]
    /// Detailed surroundings of places the world map reduces to a few points. See Packaging/coasts.py.
    private let coasts: [String: [Piece]]

    var detailedPlaces: Set<String> { Set(coasts.keys) }

    init(url: URL?, coasts: URL? = nil) {
        pieces = Self.load(url).map(\.piece)
        self.coasts = Dictionary(grouping: Self.load(coasts), by: \.place).mapValues { $0.map(\.piece) }
    }

    private static func load(_ url: URL?) -> [(place: String, piece: Piece)] {
        guard let url, let data = try? Data(contentsOf: url),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let features = json["features"] as? [[String: Any]]
        else { return [] }
        return features.compactMap { f in
            guard let data = f["properties"] as? [String: Any], let shape = f["geometry"] as? [String: Any],
                let code = data["ISO_A2_EH"] as? String,
                let x = data["LABEL_X"] as? Double, let y = data["LABEL_Y"] as? Double,
                let raw = shape["coordinates"]
            else { return nil }
            let polys: [[[[Double]]]]
            if let poly = raw as? [[[Double]]] {
                polys = [poly]
            } else if let multi = raw as? [[[[Double]]]] {
                polys = multi
            } else {
                return nil
            }
            let rings = polys.flatMap { $0 }.map { ring in
                Ring(ring.compactMap { xy in xy.count >= 2 ? CGPoint(x: xy[0], y: xy[1]) : nil })
            }
            return (data["PLACE"] as? String ?? "", Piece(code: code, center: CGPoint(x: x, y: y), rings: rings))
        }
    }

    lazy var world: Path = {
        var path = Path()
        for piece in pieces {
            for ring in piece.rings {
                if ring.bounds.maxY < -58 { continue }
                for (index, point) in ring.points.enumerated() {
                    let end = CGPoint(x: 347 + point.x * 1.89, y: 182 - point.y * 1.89)
                    if index == 0 { path.move(to: end) } else { path.addLine(to: end) }
                }
                path.closeSubpath()
            }
        }
        return path
    }()

    // Build a regional crop without a city coordinate or a user location.
    func paths(_ code: String, _ size: CGSize, _ hero: Bool) -> (Path, Path, Path) {
        let token = "\(code)-\(size.width)-\(size.height)-\(hero)"
        if let result = cache[token] { return result }
        let pieces = coasts[code] ?? pieces
        let region = pieces.filter { $0.code == code }
        guard let c = region.first?.center else { return (Path(), Path(), Path()) }
        let k = cos(c.y * .pi / 180)
        func near(_ point: CGPoint) -> CGPoint {
            var dx = point.x - c.x
            if dx > 180 { dx -= 360 }
            if dx < -180 { dx += 360 }
            return CGPoint(x: dx * k, y: c.y - point.y)
        }
        let w = size.width
        let h = size.height
        var bounds = CGRect.null
        for item in region {
            for p in item.rings.flatMap({ $0.points }) {
                let pt = near(p)
                if abs(pt.x) < 29, abs(pt.y) < 22 { bounds = bounds.union(CGRect(origin: pt, size: .zero)) }
            }
        }
        guard !bounds.isNull, k > 0.001, w > 0, h > 0 else { return (Path(), Path(), Path()) }
        let initialZoom = min(
            (hero ? 0.46 : 0.86) * w / max(0.3, bounds.width), h * (hero ? 0.83 : 0.82) / max(0.3, bounds.height))
        // At this map scale, show the coastline around small islands in context.
        let zoom = min(initialZoom, h / 1.2)
        let origin = CGPoint(x: w * (hero ? 0.737 : 0.5) - zoom * bounds.midX, y: h / 2 - zoom * bounds.midY)
        let rect = CGRect(origin: .zero, size: size).insetBy(dx: -8, dy: -8)
        var land = Path()
        var selection = Path()
        var grid = Path()
        let window = CGRect(
            x: c.x + (-8 - origin.x) / zoom / k, y: c.y + (origin.y - h - 8) / zoom,
            width: (w + 16) / zoom / k, height: (h + 16) / zoom)
        for item in pieces {
            for ring in item.rings {
                guard
                    ring.bounds.intersects(window) || ring.bounds.intersects(window.offsetBy(dx: -360, dy: 0))
                        || ring.bounds.intersects(window.offsetBy(dx: 360, dy: 0))
                else { continue }
                var path = Path()
                var bbox = CGRect.null
                var last: CGFloat?
                for point in ring.points {
                    let rel = near(point)
                    let pp = CGPoint(x: origin.x + rel.x * zoom, y: origin.y + rel.y * zoom)
                    if let last, abs(last - rel.x) < 180 * k { path.addLine(to: pp) } else { path.move(to: pp) }
                    last = rel.x
                    bbox = bbox.union(CGRect(origin: pp, size: .zero))
                }
                guard rect.intersects(bbox) else { continue }
                path.closeSubpath()
                if item.code == code { selection.addPath(path) } else { land.addPath(path) }
            }
        }
        let step = [0.1, 0.25, 0.5, 1.0, 2, 5, 10, 20, 30, 45].first { $0 * zoom > h / 4.7 } ?? 45
        for x in stride(
            from: origin.x.truncatingRemainder(dividingBy: step * zoom * k), through: w, by: step * zoom * k)
        {
            grid.move(to: CGPoint(x: x, y: 0))
            grid.addLine(to: CGPoint(x: x, y: h))
        }
        for y in stride(from: origin.y.truncatingRemainder(dividingBy: step * zoom), through: h, by: step * zoom) {
            grid.move(to: CGPoint(x: 0, y: y))
            grid.addLine(to: CGPoint(x: w, y: y))
        }
        if cache.count >= 64 { cache.removeAll(keepingCapacity: true) }
        cache[token] = (land, selection, grid)
        return (land, selection, grid)
    }
}
