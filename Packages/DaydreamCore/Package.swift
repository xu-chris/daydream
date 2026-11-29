// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DaydreamCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "DaydreamCore", targets: ["DaydreamCore"]),
    ],
    targets: [
        .target(
            name: "DaydreamCore",
            path: "Sources/DaydreamCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "DaydreamCoreTests",
            dependencies: ["DaydreamCore"],
            path: "Tests/DaydreamCoreTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
