#if DEBUG
    import SwiftUI
    import ScreenCaptureKit
    import ShaxKit

    /// Export this preview's own windows only. This code isn't part of the release app.
    @MainActor
    enum IllustrationExport {
        static let isRunning = CommandLine.arguments.contains("--illustrate")
        static let exampleNetwork = Link(
            service: "example", interface: "en0", address: "192.168.1.20", mask: "255.255.255.0", router: "192.168.1.1")

        static var exampleProfiles: Preferences {
            var prefs = Preferences()
            func profile(_ name: String, _ age: TimeInterval, _ servers: [(String, String, Int)]) -> Subscription {
                var feed = Subscription(
                    name: name, url: URL(string: "https://\(name.lowercased()).example.com"),
                    payload: Data(), updated: .now.addingTimeInterval(-age))
                feed.servers = servers.map {
                    Server(id: feed.prefix + $0.0, city: $0.0, transport: $0.1, latency: $0.2)
                }
                return feed
            }
            prefs.feeds = [
                profile(
                    "Pacific", 720,
                    [
                        ("Tokyo", "Trojan", 24), ("Osaka", "Shadowsocks", 31),
                        ("Singapore", "VLESS", 42), ("Hong Kong", "ShadowsocksR", 55),
                    ]),
                profile(
                    "Atlas", 10800,
                    [
                        ("San Francisco", "Hysteria 2", 106), ("London", "WireGuard", 179),
                        ("Frankfurt", "TUIC", 192),
                    ]),
            ]
            prefs.feeds[1].refresh = .sixHours
            prefs.preferredID = prefs.servers.first?.id
            prefs.rules = [
                Rule(domain: "icloud.com", destination: .direct), Rule(domain: "github.com", destination: .proxy),
                Rule(domain: "ads.example.org", destination: .block),
            ]
            prefs.deviceNetwork = exampleNetwork
            prefs.devices = [Device(name: "iPhone", id: "192.168.1.31"), Device(name: "iPad Air", id: "192.168.1.42")]
            return prefs
        }

        static var exampleTraffic: [Rates] {
            (0..<60).map { i in
                let t = Double(i)
                let down = 3.1 + 1.3 * sin(t / 4.3) + sin(t * 0.85) + 0.54 * sin(t * 1.5)
                let burst = 3.8 * exp(-pow((t - 37) / 5, 2)) + 2 * exp(-pow((t - 58) / 3, 2))
                let up = 0.9 + 0.4 * sin(t / 2.7) + 0.32 * cos(t) + 0.25 * burst
                return Rates(down: (down + burst) * 1e6, up: up * 1e6)
            }
        }
        private static let project = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

        static func run(_ model: AppModel) async {
            NSApp.setActivationPolicy(.regular)
            try? await Task.sleep(for: .milliseconds(450))
            guard let window = NSApp.windows.first(where: { $0.canBecomeMain && $0.isVisible }) else {
                print("No main window")
                NSApp.terminate(nil)
                return
            }
            let size = NSSize(width: 694, height: 586)
            window.setFrame(NSRect(origin: window.frame.origin, size: size), display: true)
            window.center()
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            NSApp.appearance = NSAppearance(named: .aqua)
            do {
                try await Task.sleep(for: .milliseconds(550))
                let folder = project.appending(path: "Design/Native")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try await capture(window, as: "Native/Welcome")
                model.prefs = exampleProfiles
                try await capture(window, as: "Native/Ready")
                model.prefs.mode = .tun
                for index in [3, 2, 0] { model.prefs.rememberServer(model.servers[index].id) }
                model.showExampleSession(exampleTraffic)
                try await capture(window, as: "Native/Connection")
                NSApp.appearance = NSAppearance(named: .darkAqua)
                try await capture(window, as: "Native/Dark")
                NSApp.appearance = NSAppearance(named: .aqua)
                model.showExampleSession([])
                model.prefs.mode = .local
                for page in Page.allCases.dropFirst() {
                    model.page = page
                    try await capture(window, as: "Native/" + page.rawValue)
                }
                model.browse("JP")
                try await capture(window, as: "Native/Servers")
                model.page = .gateway
                model.gatewayStep = .devices
                try await capture(window, as: "Native/Devices")
                model.allowAllDevices = true
                model.gatewayStep = .review
                try await capture(window, as: "Native/Review")
                model.gatewayStep = .access
            } catch {
                print("AppModel export failed: \(error)")
            }
            NSApp.terminate(nil)
        }

        @discardableResult
        private static func capture(_ window: NSWindow, as name: String) async throws -> CGImage {
            try await Task.sleep(for: .milliseconds(670))
            let image = try await screenshot(of: window.windowNumber)
            if CommandLine.arguments.contains("--website") {
                let folder = project.appending(path: ".build/site-art")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let file = folder.appending(path: URL(filePath: name).lastPathComponent + ".png")
                guard let bytes = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                else { throw CocoaError(.fileWriteUnknown) }
                try bytes.write(to: file)
                return image
            }
            let dark = name.hasSuffix("Dark")
            let plate = ZStack {
                Backdrop(dark: dark)
                Image(decorative: image, scale: 2)
                    .shadow(color: .black.opacity(0.12), radius: 2.5, y: 2)
                    .shadow(
                        color: Color(red: 0.01, green: 0.05, blue: 0.19).opacity(dark ? 0.68 : 0.24), radius: 20, y: 12)
            }
            .frame(width: CGFloat(image.width) / 2 + 128, height: CGFloat(image.height) / 2 + 112)
            .clipped()
            try render(plate, scale: 2, to: project.appending(path: "Design/\(name).png"))
            print("Exported \(name), active: \(NSApp.isActive)")
            return image
        }

        private nonisolated static func screenshot(of number: Int) async throws -> CGImage {
            let content = try await SCShareableContent.currentProcess
            guard let own = content.windows.first(where: { $0.windowID == number }) else {
                throw CocoaError(.fileNoSuchFile)
            }
            let filter = SCContentFilter(desktopIndependentWindow: own)
            let config = SCStreamConfiguration()
            config.width = Int(own.frame.width * 2)
            config.height = Int(own.frame.height * 2)
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            config.includeChildWindows = true
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        }

        private static func render(_ view: some View, scale: CGFloat, to url: URL) throws {
            let renderer = ImageRenderer(content: view)
            var bitmap: CGImage?
            renderer.render(rasterizationScale: scale) { size, draw in
                guard
                    let context = CGContext(
                        data: nil, width: Int(size.width * scale),
                        height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return }
                context.scaleBy(x: scale, y: scale)
                draw(context)
                bitmap = context.makeImage()
            }
            guard let image = bitmap,
                let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: url)
        }
    }

    private struct Backdrop: View {
        let dark: Bool
        var body: some View {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.89, green: 0.95, blue: 1),
                        Color(red: 0.66, green: 0.81, blue: 1),
                        Color(red: 0.58, green: 0.66, blue: 0.98),
                    ],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
                Ellipse()
                    .fill(
                        .linearGradient(
                            colors: [.white.opacity(0.96), .cyan.opacity(0.42), .indigo.opacity(0.1)],
                            startPoint: .top, endPoint: .bottomTrailing)
                    )
                    .frame(width: 1820, height: 900)
                    .rotationEffect(.degrees(-30))
                    .offset(x: 200, y: 305)
                    .blur(radius: 10)
                Ellipse()
                    .fill(
                        .linearGradient(
                            colors: [.white.opacity(0.81), .blue.opacity(0.2), .cyan],
                            startPoint: .bottomLeading, endPoint: .topTrailing)
                    )
                    .frame(width: 1450, height: 900)
                    .rotationEffect(.degrees(-30))
                    .offset(x: -230, y: -400)
                    .blur(radius: 16)
            }
            .frame(width: 1100, height: 840)
            .overlay(Color(red: 0.02, green: 0.04, blue: 0.16).opacity(dark ? 0.77 : 0))
            .clipped()
        }
    }
#endif
