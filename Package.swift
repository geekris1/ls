// swift-tools-version: 5.8
import PackageDescription

let package = Package(
    name: "ProximityLock",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "ProximityCore",
            targets: ["ProximityCore"]
        ),
        .executable(
            name: "ProximityLock",
            targets: ["ProximityLock"]
        )
    ],
    targets: [
        .target(
            name: "ProximityCore",
            dependencies: []
        ),
        .executableTarget(
            name: "ProximityLock",
            dependencies: ["ProximityCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreBluetooth"),
                .linkedFramework("Security"),
                .linkedFramework("IOKit"),
                .linkedFramework("ApplicationServices")
            ]
        ),
        .testTarget(
            name: "ProximityCoreTests",
            dependencies: ["ProximityCore"]
        )
    ]
)
