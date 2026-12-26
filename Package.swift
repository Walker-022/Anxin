// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "AnxinCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "AnxinCore", targets: ["AnxinCore"])],
    targets: [
        .target(name: "AnxinCore", path: "Core"),
        .testTarget(name: "AnxinCoreTests", dependencies: ["AnxinCore"], path: "Tests")
    ]
)
