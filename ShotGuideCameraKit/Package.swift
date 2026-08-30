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
        .library(name: "CameraImageKit", targets: ["CameraImageKit"]),
        .library(name: "CameraModesKit", targets: ["CameraModesKit"]),
        .library(name: "CameraInteractionKit", targets: ["CameraInteractionKit"]),
        .library(name: "PhotoCameraModeBridge", targets: ["PhotoCameraModeBridge"]),
        .library(name: "VideoCameraModeBridge", targets: ["VideoCameraModeBridge"]),
        .library(name: "PortraitCameraModeBridge", targets: ["PortraitCameraModeBridge"]),
        .library(name: "SpatialPhotoCameraModeBridge", targets: ["SpatialPhotoCameraModeBridge"]),
        .library(name: "SpatialVideoCameraModeBridge", targets: ["SpatialVideoCameraModeBridge"]),
        .library(name: "CinematicCameraModeBridge", targets: ["CinematicCameraModeBridge"]),
        .library(name: "PanoramaCameraModeBridge", targets: ["PanoramaCameraModeBridge"]),
        .library(name: "SlowMotionCameraModeBridge", targets: ["SlowMotionCameraModeBridge"]),
        .library(name: "TimeLapseCameraModeBridge", targets: ["TimeLapseCameraModeBridge"]),
        .library(name: "DualVideoCameraModeBridge", targets: ["DualVideoCameraModeBridge"]),
        .library(name: "CreatorCameraModeBridge", targets: ["CreatorCameraModeBridge"]),
        .library(name: "MultiPhotoCameraModeBridge", targets: ["MultiPhotoCameraModeBridge"]),
        .library(name: "DualAspectCameraModeBridge", targets: ["DualAspectCameraModeBridge"]),
        .library(name: "SensorEngine", targets: ["SensorEngine"]),
        .library(name: "CameraHardwareKit", targets: ["CameraHardwareKit"]),
        .library(name: "DeviceHealthKit", targets: ["DeviceHealthKit"]),
        .library(name: "CameraRuntimeKit", targets: ["CameraSessionRuntime"]),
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
        .package(path: "../Packages/CameraPreviewKit"),
        .package(path: "../Packages/PhotoCameraMode"),
        .package(path: "../Packages/VideoCameraMode"),
        .package(path: "../Packages/PortraitCameraMode"),
        .package(path: "../Packages/SpatialPhotoCameraMode"),
        .package(path: "../Packages/SpatialVideoCameraMode"),
        .package(path: "../Packages/CinematicCameraMode"),
        .package(path: "../Packages/PanoramaCameraMode"),
        .package(path: "../Packages/SlowMotionCameraMode"),
        .package(path: "../Packages/TimeLapseCameraMode"),
        .package(path: "../Packages/DualVideoCameraMode"),
        .package(path: "../Packages/CreatorCameraMode"),
        .package(path: "../Packages/MultiPhotoCameraMode"),
        .package(path: "../Packages/DualAspectCameraMode")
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
            dependencies: [
                .product(name: "CameraQualityCore", package: "CameraQualityKit"),
                .product(name: "CameraQualityRender", package: "CameraQualityKit"),
                .product(name: "CameraMediaProcessing", package: "CameraQualityKit")
            ]
        ),
        .target(
            name: "CameraLUTKit",
            dependencies: [
                .product(name: "CameraLUTCore", package: "CameraLUTKit"),
                .product(name: "CameraLUTRender", package: "CameraLUTKit")
            ]
        ),
        .target(
            name: "CameraImageKit",
            dependencies: [
                .product(name: "CameraLUTCore", package: "CameraLUTKit"),
                .product(name: "CameraLUTRender", package: "CameraLUTKit"),
                .product(name: "CameraQualityCore", package: "CameraQualityKit"),
                .product(name: "CameraQualityRender", package: "CameraQualityKit"),
                .product(name: "CameraMediaProcessing", package: "CameraQualityKit")
            ]
        ),
        .target(
            name: "CameraModesKit",
            dependencies: [.product(name: "CameraContracts", package: "CameraContracts")]
        ),
        .target(
            name: "CameraInteractionKit",
            dependencies: [.product(name: "CameraContracts", package: "CameraContracts")]
        ),
        .target(
            name: "PhotoCameraModeBridge",
            dependencies: [.product(name: "PhotoCameraMode", package: "PhotoCameraMode")],
            path: "Sources/PhotoCameraMode"
        ),
        .target(
            name: "VideoCameraModeBridge",
            dependencies: [.product(name: "VideoCameraMode", package: "VideoCameraMode")],
            path: "Sources/VideoCameraMode"
        ),
        .target(
            name: "PortraitCameraModeBridge",
            dependencies: [.product(name: "PortraitCameraMode", package: "PortraitCameraMode")],
            path: "Sources/PortraitCameraMode"
        ),
        .target(
            name: "SpatialPhotoCameraModeBridge",
            dependencies: [.product(name: "SpatialPhotoCameraMode", package: "SpatialPhotoCameraMode")],
            path: "Sources/SpatialPhotoCameraMode"
        ),
        .target(
            name: "SpatialVideoCameraModeBridge",
            dependencies: [.product(name: "SpatialVideoCameraMode", package: "SpatialVideoCameraMode")],
            path: "Sources/SpatialVideoCameraMode"
        ),
        .target(name: "CinematicCameraModeBridge", dependencies: [.product(name: "CinematicCameraMode", package: "CinematicCameraMode")], path: "Sources/CinematicCameraMode"),
        .target(name: "PanoramaCameraModeBridge", dependencies: [.product(name: "PanoramaCameraMode", package: "PanoramaCameraMode")], path: "Sources/PanoramaCameraMode"),
        .target(name: "SlowMotionCameraModeBridge", dependencies: [.product(name: "SlowMotionCameraMode", package: "SlowMotionCameraMode")], path: "Sources/SlowMotionCameraMode"),
        .target(name: "TimeLapseCameraModeBridge", dependencies: [.product(name: "TimeLapseCameraMode", package: "TimeLapseCameraMode")], path: "Sources/TimeLapseCameraMode"),
        .target(name: "DualVideoCameraModeBridge", dependencies: [.product(name: "DualVideoCameraMode", package: "DualVideoCameraMode")], path: "Sources/DualVideoCameraMode"),
        .target(name: "CreatorCameraModeBridge", dependencies: [.product(name: "CreatorCameraMode", package: "CreatorCameraMode")], path: "Sources/CreatorCameraMode"),
        .target(name: "MultiPhotoCameraModeBridge", dependencies: [.product(name: "MultiPhotoCameraMode", package: "MultiPhotoCameraMode")], path: "Sources/MultiPhotoCameraMode"),
        .target(name: "DualAspectCameraModeBridge", dependencies: [.product(name: "DualAspectCameraMode", package: "DualAspectCameraMode")], path: "Sources/DualAspectCameraMode"),
        .target(
            name: "SensorEngine",
            dependencies: [.product(name: "CameraEngineCore", package: "CameraEngineKit")]
        ),
        .target(
            name: "CameraHardwareKit",
            dependencies: [
                .product(name: "CameraContracts", package: "CameraContracts"),
                .product(name: "CameraEngineCore", package: "CameraEngineKit")
            ]
        ),
        .target(
            name: "DeviceHealthKit",
            dependencies: [.product(name: "CameraContracts", package: "CameraContracts")]
        ),
        .target(
            name: "CameraSessionRuntime",
            dependencies: [.product(name: "CameraContracts", package: "CameraContracts")]
        ),
        .target(
            name: "DualCameraEngine",
            dependencies: ["CameraCore", "DeviceHealthKit", "ImagePipeline", "LUTKit"]
        ),
        .target(
            name: "CameraOverlayKit",
            dependencies: [.product(name: "CameraOverlayCore", package: "CameraOverlayKit")]
        ),
        .target(
            name: "ImagePipeline",
            dependencies: [
                .product(name: "CameraQualityCore", package: "CameraQualityKit"),
                .product(name: "CameraQualityRender", package: "CameraQualityKit"),
                .product(name: "CameraMediaProcessing", package: "CameraQualityKit")
            ]
        ),
        .target(
            name: "LUTKit",
            dependencies: [
                .product(name: "CameraLUTCore", package: "CameraLUTKit"),
                .product(name: "CameraLUTRender", package: "CameraLUTKit")
            ]
        ),
        .testTarget(name: "CameraCoreTests", dependencies: ["CameraCore"]),
        .testTarget(
            name: "CameraModesKitTests",
            dependencies: [
                "CameraModesKit",
                .product(name: "CameraContracts", package: "CameraContracts")
            ]
        ),
        .testTarget(
            name: "CameraInteractionKitTests",
            dependencies: [
                "CameraInteractionKit",
                .product(name: "CameraContracts", package: "CameraContracts")
            ]
        ),
        .testTarget(name: "SensorEngineTests", dependencies: ["SensorEngine", "CameraCore"]),
        .testTarget(
            name: "CameraHardwareKitTests",
            dependencies: ["CameraHardwareKit"]
        ),
        .testTarget(name: "DeviceHealthKitTests", dependencies: ["DeviceHealthKit"]),
        .testTarget(
            name: "CameraSessionRuntimeTests",
            dependencies: ["CameraSessionRuntime"]
        ),
        .testTarget(name: "DualCameraEngineTests", dependencies: ["DualCameraEngine"]),
        .testTarget(name: "CameraOverlayKitTests", dependencies: ["CameraOverlayKit", "CameraCore"]),
        .testTarget(name: "ImagePipelineTests", dependencies: ["ImagePipeline", "CameraCore"]),
        .testTarget(name: "LUTKitTests", dependencies: ["LUTKit"])
    ]
)
