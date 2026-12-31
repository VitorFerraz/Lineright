// swift-tools-version:6.1
import PackageDescription

let package = Package(
    name: "WritingModel",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", exact: "2.31.3"),
    ],
    targets: [
        .executableTarget(name: "WritingModel", dependencies: [
            .product(name: "MLXLLM", package: "mlx-swift-lm"),
            .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
        ]),
    ]
)
