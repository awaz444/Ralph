// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Ralph",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Ralph", targets: ["Ralph"]), .library(name: "RalphCore", targets: ["RalphCore"])],
    targets: [
        .target(name: "RalphCore"),
        .executableTarget(name: "Ralph", dependencies: ["RalphCore"]),
        .testTarget(name: "RalphCoreTests", dependencies: ["RalphCore"])
    ],
    swiftLanguageModes: [.v5]
)
