// swift-tools-version:5.9
// PuttCore: Foundation-only logic for Putt In Work. Must build and test on Linux.
import PackageDescription

let package = Package(
    name: "PuttCore",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "PuttCore", targets: ["PuttCore"]),
    ],
    targets: [
        .target(name: "PuttCore"),
        .testTarget(name: "PuttCoreTests", dependencies: ["PuttCore"]),
    ]
)
