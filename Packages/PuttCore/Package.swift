// swift-tools-version:5.9
// PuttCore: Foundation-only logic for Putt In Work. Must build and test on Linux.
import PackageDescription

let package = Package(
    name: "PuttCore",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "PuttCore", targets: ["PuttCore"]),
        .library(name: "PuttFixtures", targets: ["PuttFixtures"]),
        .executable(name: "fixturegen", targets: ["fixturegen"]),
    ],
    targets: [
        .target(name: "PuttCore"),
        // Synthetic overhead-camera clips with known truth. Shares no code with PuttCore on
        // purpose (TRACKING.md section 9): the renderer must not inherit the tracker's bugs.
        .target(name: "PuttFixtures"),
        .executableTarget(name: "fixturegen", dependencies: ["PuttFixtures"]),
        // PuttCoreTests may use PuttFixtures as an independent reference (tests only).
        .testTarget(name: "PuttCoreTests", dependencies: ["PuttCore", "PuttFixtures"]),
        .testTarget(name: "PuttFixturesTests", dependencies: ["PuttFixtures"]),
    ]
)
