// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AntigravitySwitcher",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(
            name: "AntigravitySwitcher",
            targets: ["AntigravitySwitcher"]
        )
    ],
    targets: [
        .executableTarget(
            name: "AntigravitySwitcher",
            path: "Sources/AntigravitySwitcher"
        )
    ]
)
