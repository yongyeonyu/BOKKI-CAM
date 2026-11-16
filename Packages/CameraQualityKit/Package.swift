// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CameraQualityKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "CameraQualityCore", targets: ["CameraQualityCore"]),
        .library(name: "CameraQualityRender", targets: ["CameraQualityRender"]),
        .library(name: "CameraMediaProcessing", targets: ["CameraMediaProcessing"])
    ],
    dependencies: [
        .package(path: "../CameraContracts"),
        .package(path: "../CameraLUTKit")
    ],
    targets: [
        .target(
            name: "CameraQualityCore",
            dependencies: [.product(name: "CameraContracts", package: "CameraContracts")]
        ),
        .target(
            name: "CameraQualityRender",
            dependencies: [
                "CameraQualityCore",
                .product(name: "CameraContracts", package: "CameraContracts"),
                .product(name: "CameraLUTCore", package: "CameraLUTKit"),
                .product(name: "CameraLUTRender", package: "CameraLUTKit")
            ]
        ),
        .target(
            name: "CameraMediaProcessing",
            dependencies: [
                "CameraQualityCore",
                "CameraQualityRender",
                .product(name: "CameraContracts", package: "CameraContracts"),
                .product(name: "CameraLUTCore", package: "CameraLUTKit"),
                .product(name: "CameraLUTRender", package: "CameraLUTKit")
            ]
        ),
        .testTarget(name: "CameraQualityCoreTests", dependencies: ["CameraQualityCore"]),
        .testTarget(
            name: "CameraQualityRenderTests",
            dependencies: [
                "CameraQualityRender",
                "CameraQualityCore",
                .product(name: "CameraContracts", package: "CameraContracts"),
                .product(name: "CameraLUTCore", package: "CameraLUTKit")
            ]
        ),
        .testTarget(
            name: "CameraMediaProcessingTests",
            dependencies: [
                "CameraMediaProcessing",
                "CameraQualityCore",
                .product(name: "CameraContracts", package: "CameraContracts"),
                .product(name: "CameraLUTCore", package: "CameraLUTKit"),
                .product(name: "CameraLUTRender", package: "CameraLUTKit")
            ]
        )
    ]
)
