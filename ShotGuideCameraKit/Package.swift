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
        .library(name: "SensorEngine", targets: ["SensorEngine"]),
        .library(name: "DualCameraEngine", targets: ["DualCameraEngine"]),
        .library(name: "CameraOverlayKit", targets: ["CameraOverlayKit"]),
        .library(name: "ImagePipeline", targets: ["ImagePipeline"]),
        .library(name: "LUTKit", targets: ["LUTKit"])
    ],
    targets: [
        .target(name: "CameraCore"),
        .target(name: "SensorEngine", dependencies: ["CameraCore"]),
        .target(name: "DualCameraEngine", dependencies: ["CameraCore", "ImagePipeline", "LUTKit"]),
        .target(name: "CameraOverlayKit", dependencies: ["CameraCore"]),
        .target(name: "ImagePipeline", dependencies: ["CameraCore", "LUTKit"]),
        .target(name: "LUTKit", dependencies: ["CameraCore"]),
        .testTarget(name: "CameraCoreTests", dependencies: ["CameraCore"]),
        .testTarget(name: "SensorEngineTests", dependencies: ["SensorEngine"]),
        .testTarget(name: "DualCameraEngineTests", dependencies: ["DualCameraEngine"]),
        .testTarget(name: "CameraOverlayKitTests", dependencies: ["CameraOverlayKit"]),
        .testTarget(name: "ImagePipelineTests", dependencies: ["ImagePipeline"]),
        .testTarget(name: "LUTKitTests", dependencies: ["LUTKit"])
    ]
)
