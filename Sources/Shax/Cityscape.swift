import SwiftUI

/// A small vector vignette tied to the selected sample server. No map or location access.
struct Cityscape: View {
    let city: String
    @Environment(\.colorScheme) private var appearance

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 300, y: size.height / 150)
            var scene = SkylineDrawing(context: context, dark: appearance == .dark)
            scene.draw(city)
        }
        .aspectRatio(2, contentMode: .fit)
        .mask {
            LinearGradient(colors: [.clear, .black, .black, .black, .black, .black, .clear],
                           startPoint: .leading, endPoint: .trailing)
                .mask(LinearGradient(stops: [
                    .init(color: .clear, location: 0), .init(color: .black, location: 0.15),
                    .init(color: .black, location: 0.79), .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom))
        }
        .accessibilityHidden(true)
    }
}

private struct SkylineDrawing {
    var context: GraphicsContext
    let dark: Bool
    let white = Color.white
    let ink = Color(red: 0.12, green: 0.37, blue: 0.63)
    let coral = Color(red: 0.97, green: 0.34, blue: 0.22)
    var blue: Color { dark ? Color(red: 0.42, green: 0.72, blue: 1) : ink }
    var sun: Color { dark ? .white : Color(red: 1, green: 0.68, blue: 0.36) }

    mutating func draw(_ city: String) {
        let sky = dark ? [Color.indigo.opacity(0.4), ink, .purple.opacity(0.4)] :
            [Color.cyan.opacity(0.14), Color(red: 0.79, green: 0.91, blue: 1),
             Color(red: 1, green: 0.94, blue: 0.84)]
        let frame = Path(CGRect(x: 0, y: 0, width: 300, height: 150))
        context.fill(frame, with: .linearGradient(.init(colors: sky),
                                                  startPoint: .zero, endPoint: .init(x: 0, y: 104)))
        let light = CGPoint(x: 134, y: 45)
        context.fill(frame, with: .radialGradient(.init(colors: [sun.opacity(0.38), .clear]),
                                                 center: light, startRadius: 9, endRadius: 65))
        context.fill(Path(ellipseIn: CGRect(x: 121, y: 32, width: 26, height: 26)), with: .color(sun))
        for (x, y, w): (CGFloat, CGFloat, CGFloat) in [(60, 35, 26), (79, 30, 24), (215, 53, 47), (222, 46, 18)] {
            line([x,y, x+w,y], white.opacity(dark ? 0.15 : 0.76), 2.5)
        }

        if city == "Tokyo" {
            polygon([12,96, 48,78, 70,61, 81,49, 94,49, 111,65, 131,78, 170,93],
                    dark ? ink : Color(red: 0.54, green: 0.74, blue: 0.95))
            polygon([81,49, 94,49, 112,66, 97,59, 99,64, 91,59, 88,65, 84,58, 73,65, 77,58, 65,65],
                    white.opacity(0.94))
        }
        polygon([0,75, 25,68, 55,80, 80,85, 104,76, 121,73, 152,85, 187,83, 222,64, 248,73, 285,62, 300,78, 300,120, 0,120],
                blue.opacity(0.24))
        buildings(base: 111, maxHeight: 30, seed: 13, tone: dark ? ink : Color(red: 0.56, green: 0.75, blue: 0.91))
        buildings(base: 118, maxHeight: 39, seed: 28, tone: dark ? .indigo.opacity(0.75) : Color(red: 0.33, green: 0.61, blue: 0.85))
        landmark(city)
        buildings(base: 120, maxHeight: 13, seed: 9, tone: dark ? ink : Color(red: 0.21, green: 0.48, blue: 0.72))

        let sea = Path(CGRect(x: 0, y: 120, width: 300, height: 30))
        context.fill(sea, with: .linearGradient(.init(colors: [blue.opacity(0.52), .clear]),
                                               startPoint: .init(x: 0, y: 120), endPoint: .init(x: 0, y: 146)))
        for i in 0..<32 {
            let x = CGFloat(i * 49 % 300), y = CGFloat(122 + i * 7 % 16)
            line([x,y, x+CGFloat(3 + i % 13),y], white.opacity(0.58), 1.1)
        }
    }

    mutating func buildings(base: CGFloat, maxHeight: Int, seed: Int, tone: Color) {
        var x: CGFloat = 0
        var n = seed
        while x < 300 {
            n = (n * 37 + 23) % 997
            let w = CGFloat(5 + n % 12), h = CGFloat(4 + n % maxHeight)
            let y = base - h
            rect(x, y, w, h, tone)
            rect(x + w * 0.68, y, w * 0.32, h, ink.opacity(0.34))
            if n % 2 == 0 { rect(x + 2, y - 2, w / 3, 2, tone) }
            if w >= 8 {
                for row in stride(from: y + 3, to: base - 1, by: 4) {
                    rect(x + 2, row, w * 0.38, 1.1, dark ? .yellow.opacity(0.66) : .white.opacity(0.53))
                }
            }
            x += w + 1
        }
    }

    mutating func landmark(_ city: String) {
        switch city {
        case "Tokyo":
            // The taper and the pair of white observation decks read even at menu size.
            line([184,18, 184,67], coral, 2.2)
            for y: CGFloat in [23,30,37] { rect(182.7, y, 2.6, 3, white) }
            for side: CGFloat in [-1, 1] {
                let edge: [CGFloat] = [184+side*1.6,39, 184+side*4,71, 184+side*9,93, 184+side*19,114]
                line(edge, coral, 3.4)
                line([184+side*3,62, 184-side*5,76, 184+side*9,93, 184-side*14,106], coral, 1.7)
                line([184+side*9,93,184+side*9,98], white, 2)
            }
            for (y,w): (CGFloat, CGFloat) in [(42,7), (70,14), (91,22)] {
                rect(184-w/2, y, w, 5, coral)
                rect(184-w/2, y+1, w, 2, white)
            }
            rect(166, 105, 36, 3, coral)
        case "Osaka":
            for i in 0..<5 {
                let y = CGFloat(101-i*11), w = CGFloat(33-i*4)
                rect(179-w, y-10, 2*w, 12, white)
                polygon([173-w,y-6, 179,y-19, 185+w,y-6], .teal)
                rect(178-w, y-4, 2*w, 2, ink)
            }
            line([179,38,179,50], .orange, 2)
        case "Singapore":
            for x: CGFloat in [139,162,185] {
                polygon([x,110, x+4,55, x+18,55, x+21,111], blue)
                rect(x+11, 55, 2, 52, .white.opacity(0.55))
            }
            polygon([125,49, 217,47, 201,57, 139,57], .white)
            line([127,49, 216,47], .teal, 3)
        case "Hong Kong", "Frankfurt":
            polygon([157,110, 157,64, 168,51, 178,38, 185,49, 185,109], blue)
            line([168,74,168,34], blue, 1.6)
            line([175,72,175,24], blue, 1.6)
            line([158,64,184,84,158,105,158,64,184,105], white.opacity(0.8), 1.6)
            if city == "Frankfurt" { rect(194,59,17,54,ink); rect(199,48,10,15,ink) }
        case "Seoul":
            polygon([75,118,135,97,174,78,205,82,261,118], ink)
            line([186,20,186,83], coral, 1.6)
            rect(183, 48, 6, 35, white)
            rect(178, 40, 16, 11, blue)
            rect(178, 48, 16, 2, white)
        case "San Francisco":
            for x: CGFloat in [95,205] {
                rect(x-3, 42, 6, 78, coral)
                rect(x-7, 48, 14, 4, coral)
            }
            for i in 0...44 {
                let x = CGFloat(i)*5 + 40
                let t = (x-150)/55
                let y = abs(t) <= 1 ? 46 + 34*(1-t*t) : 46 + 50*(abs(t)-1)
                line([x,y, x,98], coral.opacity(0.74), 0.9)
                if i > 0 {
                    let p = t - 5/55
                    let py = abs(p) <= 1 ? 46 + 34*(1-p*p) : 46 + 50*(abs(p)-1)
                    line([x-5,py, x,y], coral, 2)
                }
            }
            rect(30, 96, 240, 4, coral)
        case "London":
            rect(174, 55, 20, 56, .orange)
            polygon([172,56,184,25,196,56], ink)
            context.fill(Path(ellipseIn: CGRect(x: 177,y: 58,width: 14,height: 14)), with: .color(white))
            line([184,60,184,65,188,67], ink, 1.4)
            context.stroke(Path(ellipseIn: CGRect(x: 75,y: 63,width: 53,height: 53)), with: .color(blue), lineWidth: 2)
            line([91,113,101,89,113,113], blue, 2)
        default:
            break
        }
    }

    mutating func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Color) {
        context.fill(Path(CGRect(x: x, y: y, width: w, height: h)), with: .color(color))
    }

    func path(_ points: [CGFloat]) -> Path {
        Path { path in
            path.move(to: .init(x: points[0], y: points[1]))
            for i in stride(from: 2, to: points.count, by: 2) {
                path.addLine(to: .init(x: points[i], y: points[i+1]))
            }
        }
    }

    mutating func polygon(_ points: [CGFloat], _ color: Color) {
        context.fill(path(points), with: .color(color))
    }

    mutating func line(_ points: [CGFloat], _ color: Color, _ width: CGFloat) {
        context.stroke(path(points), with: .color(color),
                       style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }
}
