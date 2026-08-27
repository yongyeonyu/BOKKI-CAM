// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ShotGuideCameraKit",
    platforms: [
        .iOS(.v26),
        .macOS(.v26)
    ],
    products: [
        .library(name: "CameraCore", targets: ["CameraCore"]),
        .library(name: "CameraEngineKit", targets: ["CameraEngineKit"]),
        .library(name: "CameraPreviewKit", targets: ["CameraPreviewKit"]),
        .library(name: "CameraQualityKit", targets: ["CameraQualityKit"]),
        .library(name: "CameraLUTKit", targets: ["CameraLUTKit"]),
        .library(name: "SensorEngine", targets: ["SensorEngine"]),
        .library(name: "DualCameraEngine", targets: ["DualCameraEngine"]),
        .library(name: "CameraOverlayKit", targets: ["CameraOverlayKit"]),
        .library(name: "ImagePipeline", targets: ["ImagePipeline"]),
        .library(name: "LUTKit", targets: ["LUTKit"])
    ],
    dependencies: [
        .package(path: "../Packages/CameraContracts"),
        .package(path: "../Packages/CameraEngineKit"),
        .package(path: "../Packages/CameraLUTKit"),
        .package(path: "../Packages/CameraQualityKit"),
        .package(path: "../Packages/CameraOverlayKit"),
        .package(path: "../Packages/CameraPreviewKit")
    ],
    targets: [
        .target(
            name: "CameraCore",
            dependencies: [.product(name: "CameraContracts", package: "CameraContracts")]
        ),
        .target(
            name: "CameraEngineKit",
            dependencies: [.product(name: "CameraEngineCore", package: "CameraEngineKit")]
        ),
        .target(
            name: "CameraPreviewKit",
            dependencies: [.product(name: "CameraPreviewCore", package: "CameraPreviewKit")]
        ),
        .target(
            name: "CameraQualityKit",
            dependencies: [.product(name: "CameraQualityCore", package: "CameraQualityKit")]
        ),
        .target(
            name: "CameraLUTKit",
            dependencies: [.product(name: "CameraLUTCore", package: "CameraLUTKit")]
        ),
        .target(
            name: "SensorEngine",
            dependencies: [.product(name: "CameraEngineCore", package: "CameraEngineKit")]
        ),
        .target(name: "DualCameraEngine", dependencies: ["CameraCore", "ImagePipeline", "LUTKit"]),
        .target(
            name: "CameraOverlayKit",
            dependencies: [.product(name: "CameraOverlayCore", package: "CameraOverlayKit")]
        ),
        .target(
            name: "ImagePipeline",
            dependencies: [.product(name: "CameraQualityCore", package: "CameraQualityKit")]
        ),
        .target(
            name: "LUTKit",
            dependencies: [.product(name: "CameraLUTCore", package: "CameraLUTKit")]
        ),
        .testTarget(name: "CameraCoreTests", dependencies: ["CameraCore"]),
        .testTarget(name: "SensorEngineTests", dependencies: ["SensorEngine"]),
        .testTarget(name: "DualCameraEngineTests", dependencies: ["DualCameraEngine"]),
        .testTarget(name: "CameraOverlayKitTests", dependencies: ["CameraOverlayKit"]),
        .testTarget(name: "ImagePipelineTests", dependencies: ["ImagePipeline"]),
        .testTarget(name: "LUTKitTests", dependencies: ["LUTKit"])
    ]
)
