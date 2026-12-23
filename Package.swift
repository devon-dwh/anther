// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Aether",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Aether", targets: ["Aether"])
    ],
    targets: [
        .executableTarget(
            name: "Aether",
            path: "Sources/Aether",
            swiftSettings: [
                .unsafeFlags(["-parse-as-library"])
            ]
        ),
        .testTarget(
            name: "AetherTests",
            dependencies: ["Aether"],
            path: "Tests/AetherTests"
        )
    ]
)
