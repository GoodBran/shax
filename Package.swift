// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Span",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "Span", targets: ["Shax"])],
    // Reads server details from Clash profiles.
    dependencies: [.package(url: "https://github.com/jpsim/Yams.git", exact: "6.2.1")],
    targets: [
        .target(name: "ShaxKit"),
        .executableTarget(name: "Shax", dependencies: ["ShaxKit", "Yams"], resources: [
            .process("Artwork/Span.icns"), .process("Artwork/Assets.car"), .process("Artwork/World.geojson"),
            .process("Artwork/Coasts.geojson"), .copy("Artwork/Flags")
        ]),
        .executableTarget(name: "ShaxGuard", dependencies: ["ShaxKit"]),
        .testTarget(name: "ShaxTests", dependencies: ["Shax", "ShaxKit"])
    ]
)
