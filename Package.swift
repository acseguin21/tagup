// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "tagup",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "tagup", targets: ["tagup"]),
    ],
    targets: [
        .target(name: "TagupCore"),
        .executableTarget(name: "tagup", dependencies: ["TagupCore"]),
        .testTarget(name: "TagupCoreTests", dependencies: ["TagupCore"]),
    ]
)
