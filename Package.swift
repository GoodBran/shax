// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Span",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "Span", targets: ["Shax"])],
    targets: [
        .target(name: "ShaxKit"),
        .executableTarget(name: "Shax", dependencies: ["ShaxKit"], resources: [.process("Artwork")]),
        .executableTarget(name: "ShaxGuard", dependencies: ["ShaxKit"]),
        .testTarget(name: "ShaxTests", dependencies: ["Shax", "ShaxKit"])
    ]
)
