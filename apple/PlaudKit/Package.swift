// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "PlaudKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "PlaudKit", targets: ["PlaudKit"]),
        .executable(name: "plaudctl", targets: ["plaudctl"]),
    ],
    targets: [
        .target(name: "PlaudKit"),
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
        .testTarget(name: "PlaudKitTests", dependencies: ["PlaudKit"]),
    ]
)
