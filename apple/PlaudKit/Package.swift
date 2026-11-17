// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "PlaudKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "PlaudKit", targets: ["PlaudKit"]),
        .library(name: "PlaudTranscribe", targets: ["PlaudTranscribe"]),
        .library(name: "PlaudInsights", targets: ["PlaudInsights"]),
        .executable(name: "plaudctl", targets: ["plaudctl"]),
        .executable(name: "scribe", targets: ["scribe"]),
        .executable(name: "insight", targets: ["insight"]),
    ],
    dependencies: [
        // On-device Whisper (Core ML). Models are NOT bundled: they are downloaded on request.
        .package(url: "https://github.com/argmaxinc/WhisperKit", exact: "1.1.1"),
    ],
    targets: [
        .target(name: "PlaudKit"),
        .target(name: "PlaudTranscribe", dependencies: [
            "PlaudKit",
            .product(name: "WhisperKit", package: "WhisperKit"),
        ]),
        .executableTarget(
            name: "plaudctl",
            dependencies: ["PlaudKit"],
            exclude: ["Info.plist"],
            linkerSettings: [
                // CoreBluetooth aborts unless the binary carries NSBluetoothAlwaysUsageDescription.
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                              "-Xlinker", "Sources/plaudctl/Info.plist"]),
            ]
        ),
        .executableTarget(name: "scribe", dependencies: ["PlaudKit", "PlaudTranscribe"]),
        // Titles (Apple's on-device model) and Claude text features (API key or the user's own Claude Code).
        .target(name: "PlaudInsights", dependencies: ["PlaudKit"]),
        .executableTarget(name: "insight", dependencies: ["PlaudKit", "PlaudInsights"]),
        .testTarget(name: "PlaudKitTests", dependencies: ["PlaudKit"]),
    ]
)
