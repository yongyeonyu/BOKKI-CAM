// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CameraQualityKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "CameraQualityCore", targets: ["CameraQualityCore"])],
    dependencies: [
        .package(path: "../CameraContracts"),
        .package(path: "../CameraLUTKit")
    ],
    targets: [
        .target(
            name: "CameraQualityCore",
            dependencies: [
                .product(name: "CameraContracts", package: "CameraContracts"),
                .product(name: "CameraLUTCore", package: "CameraLUTKit")
            ]
        ),
        .testTarget(name: "CameraQualityCoreTests", dependencies: ["CameraQualityCore"])
    ]
)
