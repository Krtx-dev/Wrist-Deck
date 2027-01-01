// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WristDeckCore",
    platforms: [.macOS(.v15), .iOS(.v18), .watchOS(.v11)],
    products: [.library(name: "WristDeckCore", targets: ["WristDeckCore"])],
    targets: [
        .target(name: "WristDeckCore"),
        .testTarget(name: "WristDeckCoreTests", dependencies: ["WristDeckCore"]),
    ]
)
