// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HiveDeck",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "HiveDeckCore", targets: ["HiveDeckCore"]),
        .library(name: "HiveDeckDiscovery", targets: ["HiveDeckDiscovery"]),
        .library(name: "HiveDeckTelemetry", targets: ["HiveDeckTelemetry"]),
        .library(name: "HiveDeckMLX", targets: ["HiveDeckMLX"]),
        .library(name: "HiveDeckResilience", targets: ["HiveDeckResilience"]),
        .library(name: "HiveDeckUI", targets: ["HiveDeckUI"]),
        .executable(name: "HiveDeckApp", targets: ["HiveDeckApp"]),
        .executable(name: "HiveDeckPeerCLI", targets: ["HiveDeckPeerCLI"])
    ],
    targets: [
        .target(
            name: "HiveDeckCore",
            dependencies: []
        ),
        .target(
            name: "HiveDeckDiscovery",
            dependencies: ["HiveDeckCore"]
        ),
        .target(
            name: "HiveDeckTelemetry",
            dependencies: ["HiveDeckCore"]
        ),
        .target(
            name: "HiveDeckMLX",
            dependencies: ["HiveDeckCore", "HiveDeckTelemetry"]
        ),
        .target(
            name: "HiveDeckResilience",
            dependencies: ["HiveDeckCore", "HiveDeckTelemetry", "HiveDeckMLX"]
        ),
        .target(
            name: "HiveDeckUI",
            dependencies: [
                "HiveDeckCore",
                "HiveDeckDiscovery",
                "HiveDeckTelemetry",
                "HiveDeckMLX",
                "HiveDeckResilience"
            ]
        ),
        .executableTarget(
            name: "HiveDeckApp",
            dependencies: ["HiveDeckCore", "HiveDeckUI"]
        ),
        .executableTarget(
            name: "HiveDeckPeerCLI",
            dependencies: [
                "HiveDeckCore",
                "HiveDeckDiscovery",
                "HiveDeckTelemetry",
                "HiveDeckMLX",
                "HiveDeckResilience"
            ]
        ),
        .testTarget(
            name: "HiveDeckTests",
            dependencies: [
                "HiveDeckCore",
                "HiveDeckDiscovery",
                "HiveDeckTelemetry",
                "HiveDeckMLX",
                "HiveDeckResilience",
                "HiveDeckUI"
            ]
        )
    ]
)
