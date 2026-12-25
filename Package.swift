// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Shax",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "ShaxKit"),
        .executableTarget(name: "Shax", dependencies: ["ShaxKit"], resources: [.process("Artwork")]),
        .executableTarget(name: "ShaxGuard", dependencies: ["ShaxKit"]),
        .testTarget(name: "ShaxTests", dependencies: ["Shax", "ShaxKit"])
    ]
)
