// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Bubblegum",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Bubblegum", targets: ["Bubblegum"])
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", from: "1.2.0"),
        // BUB-39: in-app updates. 2.10+ needs macOS 12+.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1")
    ],
    targets: [
        .target(
            name: "BubblegumCore",
            path: "Sources/BubblegumCore"
        ),
        .executableTarget(
            name: "Bubblegum",
            dependencies: [
                "BubblegumCore",
                .product(name: "SwiftTerm", package: "SwiftTerm"),
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/Bubblegum"
        ),
        .testTarget(
            name: "BubblegumCoreTests",
            dependencies: ["BubblegumCore"],
            path: "Tests/BubblegumCoreTests"
        )
    ]
)
