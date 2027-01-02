// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "HiveDeck",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "HiveDeckCore", targets: ["HiveDeckCore"]),
        .library(name: "HiveDeckModelFit", targets: ["HiveDeckModelFit"]),
        .library(name: "HiveDeckDiscovery", targets: ["HiveDeckDiscovery"]),
        .library(name: "HiveDeckTelemetry", targets: ["HiveDeckTelemetry"]),
        .library(name: "HiveDeckMLX", targets: ["HiveDeckMLX"]),
        .library(name: "HiveDeckResilience", targets: ["HiveDeckResilience"]),
        .library(name: "HiveDeckUI", targets: ["HiveDeckUI"]),
        .executable(name: "HiveDeckApp", targets: ["HiveDeckApp"]),
        .executable(name: "HiveDeckWorker", targets: ["HiveDeckWorker"]),
        .executable(name: "HiveDeckPeerCLI", targets: ["HiveDeckPeerCLI"])
    ],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift", .upToNextMinor(from: "0.33.0")),
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", .upToNextMinor(from: "3.33.0")),
        .package(url: "https://github.com/huggingface/swift-huggingface", from: "0.9.0"),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.3.0")
    ],
    targets: [
        .target(
            name: "HiveDeckCore",
            dependencies: []
        ),
        .target(
            name: "HiveDeckModelFit",
            dependencies: ["HiveDeckCore"]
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
            dependencies: [
                "HiveDeckCore",
                "HiveDeckModelFit",
                "HiveDeckTelemetry",
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "MLXHuggingFace", package: "mlx-swift-lm"),
                .product(name: "HuggingFace", package: "swift-huggingface"),
                .product(name: "Tokenizers", package: "swift-transformers")
            ]
        ),
        .target(
            name: "HiveDeckResilience",
            dependencies: ["HiveDeckCore", "HiveDeckTelemetry", "HiveDeckMLX"]
        ),
        .target(
            name: "HiveDeckUI",
            dependencies: [
                "HiveDeckCore",
                "HiveDeckModelFit",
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
            name: "HiveDeckWorker",
            dependencies: [
                "HiveDeckCore",
                "HiveDeckModelFit",
                "HiveDeckTelemetry",
                "HiveDeckMLX",
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "MLXHuggingFace", package: "mlx-swift-lm"),
                .product(name: "HuggingFace", package: "swift-huggingface"),
                .product(name: "Tokenizers", package: "swift-transformers")
            ]
        ),
        .executableTarget(
            name: "HiveDeckPeerCLI",
            dependencies: [
                "HiveDeckCore",
                "HiveDeckModelFit",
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
                "HiveDeckModelFit",
                "HiveDeckDiscovery",
                "HiveDeckTelemetry",
                "HiveDeckMLX",
                "HiveDeckResilience",
                "HiveDeckUI"
            ]
        )
    ]
)
