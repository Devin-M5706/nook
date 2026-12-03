// swift-tools-version:6.0
import PackageDescription

// Nook has zero third-party dependencies. Keep it that way: it runs all day in the
// background, and every dependency is something that can break while nobody watches.
let package = Package(
    name: "Nook",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Nook", targets: ["NookApp"]),
        .executable(name: "nook-bench", targets: ["NookBench"]),
    ],
    targets: [
        // Pure logic + system adapters (Spotify, Bluetooth, CoreAudio). No SwiftUI views.
        .target(
            name: "NookCore",
            path: "Sources/NookCore"
        ),
        // The agent app: notch panel, SwiftUI island, wiring.
        .executableTarget(
            name: "NookApp",
            dependencies: ["NookCore"],
            path: "Sources/NookApp"
        ),
        // CI performance and accuracy metrics (scripts/measure.sh). Synthetic data only.
        .executableTarget(
            name: "NookBench",
            dependencies: ["NookCore"],
            path: "Sources/NookBench"
        ),
        .testTarget(
            name: "NookCoreTests",
            dependencies: ["NookCore"],
            path: "Tests/NookCoreTests",
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v5]
)
