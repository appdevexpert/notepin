// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "PlaudKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "PlaudKit", targets: ["PlaudKit"]),
        .library(name: "PlaudTranscribe", targets: ["PlaudTranscribe"]),
        .executable(name: "plaudctl", targets: ["plaudctl"]),
        .executable(name: "scribe", targets: ["scribe"]),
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
        .testTarget(name: "PlaudKitTests", dependencies: ["PlaudKit"]),
    ]
)
