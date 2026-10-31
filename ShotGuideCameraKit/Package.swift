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
        .library(name: "VideoModes", targets: ["VideoModes", "VideoModeRuntime"]),
        .library(name: "StillModes", targets: ["StillModes"]),
        .library(name: "MultiCameraModes", targets: ["MultiCameraModes"]),
        .library(name: "MultiCameraRuntime", targets: ["MultiCameraRuntime"]),
        .library(name: "MultiCameraModeRuntime", targets: ["MultiCameraModeRuntime"]),
        .library(name: "DualAspectModeRuntime", targets: ["DualAspectModeRuntime"]),
        .library(name: "MultiPhotoModeKit", targets: ["MultiPhotoModeKit", "MultiPhotoModeRuntime"]),
        .library(name: "PanoramaModeKit", targets: ["PanoramaModeKit"]),
        .library(name: "CameraInteractionKit", targets: ["CameraInteractionKit"]),
        .library(name: "CameraUI", targets: ["CameraUI"]),
        .library(name: "SensorEngine", targets: ["SensorEngine"]),
        .library(name: "CameraHardwareKit", targets: ["CameraHardwareKit"]),
        .library(name: "DeviceHealthKit", targets: ["DeviceHealthKit"]),
        .library(name: "CaptureEngine", targets: ["CaptureEngine"]),
        .library(name: "CameraRuntimeKit", targets: ["CameraSessionRuntime", "SingleCameraModeRuntime"]),
        .library(name: "DualCameraEngine", targets: ["DualCameraEngine"]),
        .library(name: "CameraOverlayKit", targets: ["CameraOverlayKit"]),
        .library(name: "ImagePipeline", targets: ["ImagePipeline"]),
        .library(name: "LUTKit", targets: ["LUTKit"]),
        .library(name: "PanoramaOpenCV", targets: ["PanoramaOpenCVBridge"])
    ],
    dependencies: [
        .package(path: "../Packages/CameraContracts"),
        .package(path: "../Packages/CameraEngineKit"),
        .package(path: "../Packages/CameraLUTKit"),
        .package(path: "../Packages/CameraQualityKit"),
        .package(path: "../Packages/CameraOverlayKit"),
        .package(path: "../Packages/CameraPreviewKit"),
        .package(url: "https://github.com/r0ml/JustTheBinary.git", from: "5.0.5")
    ],
    targets: [
        .target(
            name: "CameraCore",
            dependencies: [.product(name: "CameraContracts", package: "CameraContracts")],
            sources: [
                "CameraCore.swift", "UncheckedSendableBox.swift", "HorizonLeveling.swift", "HorizonLockContracts.swift", "MediaTimelineSelection.swift",
                "RealtimeVideoPairingPolicy.swift", "ScreenPiPQualityPolicy.swift", "MediaWallClock.swift",
                "RecordingElapsedClock.swift",
                "HorizonLockGeometry.swift", "HorizonLockAlgorithm.swift",
                "OneEuroFilter.swift", "HorizonGyroStabilizer.swift",
                "RecordingPhotoLibraryPolicy.swift", "RecordingCaptureActionPolicy.swift", "CaptureCallbackDeadline.swift", "AppScreenRecordingCoordinator.swift", "CaptureLUTPublicationPolicy.swift", "FinalOnlyQueueVisibilityPolicy.swift",
                "CaptureProcessingQueueOrder.swift", "CaptureProcessingWakeState.swift", "LatestPendingAnalysisWork.swift",
                "BubbleLevelHapticPolicy.swift", "BubbleLevelProjection.swift", "RideHUDMapCameraPolicy.swift",
                "RideHUDMapDirectionPolicy.swift", "RideHUDRecordingOutputPolicy.swift", "RideRecordingMetrics.swift", "PhotoLibraryLoadPhase.swift", "PhotoLibraryPaging.swift",
                "PhotoQRCodePayload.swift", "CameraPerformanceStatistics.swift", "PhotoLibraryRefreshCoordinator.swift",
                "RideHUDTimestampFormatter.swift", "CameraSessionLogExporter.swift",
                "CaptureProcessingRetryState.swift", "CaptureCompletionCache.swift", "VideoArrivalCadence.swift",
                "RegularVideoFramePacing.swift"
            ],
            resources: [.copy("ThirdPartyNotices.txt")]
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
            dependencies: [
                .product(name: "CameraContracts", package: "CameraContracts"),
                "VideoModes",
                "StillModes",
                "MultiCameraModes",
                "MultiPhotoModeKit"
            ]
        ),
        .target(
            name: "VideoModes",
            dependencies: [
                "CameraHardwareKit",
                .product(name: "CameraContracts", package: "CameraContracts")
            ]
        ),
        .target(
            name: "VideoModeRuntime",
            dependencies: ["VideoModes", "CameraHardwareKit"]
        ),
        .target(
            name: "StillModes",
            dependencies: [.product(name: "CameraContracts", package: "CameraContracts")]
        ),
        .target(
            name: "MultiCameraModes",
            dependencies: [
                "MultiCameraRecordingPolicy",
                .product(name: "CameraContracts", package: "CameraContracts")
            ]
        ),
        .target(
            name: "MultiCameraRecordingPolicy"
        ),
        .target(
            name: "MultiCameraRuntime",
            dependencies: [
                "CameraCore",
                "CameraHardwareKit",
                "MultiCameraRecordingPolicy",
                .product(name: "CameraContracts", package: "CameraContracts")
            ]
        ),
        .target(
            name: "MultiCameraModeRuntime",
            dependencies: [
                "CameraCore",
                "CameraHardwareKit",
                "DeviceHealthKit",
                "MultiCameraModes",
                "MultiCameraRuntime",
                .product(name: "CameraContracts", package: "CameraContracts")
            ]
        ),
        .target(
            name: "DualAspectModeRuntime",
            dependencies: [
                "CameraCore",
                "CameraHardwareKit",
                "CameraPreviewKit",
                "MultiCameraModes",
                "MultiCameraRuntime",
                .product(name: "CameraContracts", package: "CameraContracts")
            ]
        ),
        .target(
            name: "MultiPhotoModeKit",
            dependencies: [.product(name: "CameraContracts", package: "CameraContracts")]
        ),
        .target(
            name: "MultiPhotoModeRuntime",
            dependencies: [
                "MultiPhotoModeKit",
                "CameraCore",
                "CameraHardwareKit",
                "ImagePipeline",
                "LUTKit",
                .product(name: "CameraMediaProcessing", package: "CameraQualityKit")
            ]
        ),
        .target(
            name: "PanoramaModeKit",
            dependencies: [
                "PanoramaOpenCVBridge",
                .product(name: "CameraContracts", package: "CameraContracts")
            ]
        ),
        .target(
            name: "CameraInteractionKit",
            dependencies: [.product(name: "CameraContracts", package: "CameraContracts")]
        ),
        .target(
            name: "CameraUI",
            dependencies: [
                .product(name: "CameraContracts", package: "CameraContracts"),
                .product(name: "CameraOverlayCore", package: "CameraOverlayKit")
            ],
            resources: [.process("Resources")]
        ),
        .target(
            name: "SensorEngine",
            dependencies: [.product(name: "CameraEngineCore", package: "CameraEngineKit")]
        ),
        .target(
            name: "CameraHardwareKit",
            dependencies: [
                "CameraCore",
                .product(name: "CameraContracts", package: "CameraContracts"),
                .product(name: "CameraEngineCore", package: "CameraEngineKit")
            ]
        ),
        .target(
            name: "DeviceHealthKit",
            dependencies: [.product(name: "CameraContracts", package: "CameraContracts")]
        ),
        // ARCHHW1031: the rewritten capture engine, built beside the current services.
        .target(
            name: "CaptureEngine",
            dependencies: [
                "CameraModesKit",
                .product(name: "CameraQualityRender", package: "CameraQualityKit")
            ]
        ),
        .target(
            name: "CameraSessionRuntime",
            dependencies: [.product(name: "CameraContracts", package: "CameraContracts")]
        ),
        .target(
            name: "SingleCameraModeRuntime",
            dependencies: ["VideoModes", "VideoModeRuntime"]
        ),
        .target(
            name: "DualCameraEngine",
            dependencies: [
                "CameraCore",
                .product(name: "CameraContracts", package: "CameraContracts"),
                "DeviceHealthKit",
                "ImagePipeline",
                "LUTKit",
                "MultiCameraModes",
                .product(name: "CameraMediaProcessing", package: "CameraQualityKit")
            ]
        ),
        .target(
            name: "CameraOverlayKit",
            dependencies: [.product(name: "CameraOverlayCore", package: "CameraOverlayKit")]
        ),
        .target(
            name: "ImagePipeline",
            dependencies: [
                .product(name: "CameraContracts", package: "CameraContracts"),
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
        .target(
            name: "PanoramaOpenCVBridge",
            dependencies: [.product(name: "OpenCV", package: "JustTheBinary")],
            path: "Sources/PanoramaOpenCVBridge",
            publicHeadersPath: "include",
            cxxSettings: [
                .headerSearchPath("include")
            ],
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("OpenCL", .when(platforms: [.macOS])),
                .linkedFramework("Foundation")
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
            name: "VideoModesTests",
            dependencies: [
                "CameraCore",
                "CameraHardwareKit",
                "VideoModes",
                "VideoModeRuntime",
                .product(name: "CameraContracts", package: "CameraContracts")
            ]
        ),
        .testTarget(
            name: "StillModesTests",
            dependencies: [
                "StillModes",
                .product(name: "CameraContracts", package: "CameraContracts")
            ]
        ),
        .testTarget(
            name: "MultiCameraModesTests",
            dependencies: [
                "MultiCameraModes",
                .product(name: "CameraContracts", package: "CameraContracts")
            ]
        ),
        .testTarget(
            name: "MultiCameraRuntimeTests",
            dependencies: [
                "MultiCameraRuntime",
                "MultiCameraRecordingPolicy",
                "CameraCore",
                .product(name: "CameraContracts", package: "CameraContracts")
            ]
        ),
        .testTarget(
            name: "MultiCameraModeRuntimeTests",
            dependencies: [
                "MultiCameraModeRuntime",
                "MultiCameraModes",
                .product(name: "CameraContracts", package: "CameraContracts")
            ]
        ),
        .testTarget(
            name: "MultiPhotoModeKitTests",
            dependencies: [
                "MultiPhotoModeKit",
                .product(name: "CameraContracts", package: "CameraContracts")
            ]
        ),
        .testTarget(
            name: "MultiPhotoModeRuntimeTests",
            dependencies: ["MultiPhotoModeRuntime", "CameraCore"]
        ),
        .testTarget(
            name: "PanoramaModeKitTests",
            dependencies: [
                "PanoramaModeKit",
                "PanoramaOpenCVBridge",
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
        .testTarget(name: "CameraUITests", dependencies: ["CameraUI"]),
        .testTarget(name: "SensorEngineTests", dependencies: ["SensorEngine", "CameraCore"]),
        .testTarget(
            name: "CameraHardwareKitTests",
            dependencies: ["CameraHardwareKit"]
        ),
        .testTarget(name: "DeviceHealthKitTests", dependencies: ["DeviceHealthKit"]),
        .testTarget(name: "CaptureEngineTests", dependencies: ["CaptureEngine", "CameraModesKit"]),
        .testTarget(
            name: "CameraSessionRuntimeTests",
            dependencies: ["CameraSessionRuntime"]
        ),
        .testTarget(
            name: "SingleCameraModeRuntimeTests",
            dependencies: ["SingleCameraModeRuntime"]
        ),
        .testTarget(
            name: "DualAspectModeRuntimeTests",
            dependencies: ["DualAspectModeRuntime", "CameraCore", "MultiCameraModes"]
        ),
        .testTarget(name: "DualCameraEngineTests", dependencies: ["DualCameraEngine"]),
        .testTarget(name: "CameraOverlayKitTests", dependencies: ["CameraOverlayKit", "CameraCore"]),
        .testTarget(name: "ImagePipelineTests", dependencies: ["ImagePipeline", "CameraCore"]),
        .testTarget(name: "LUTKitTests", dependencies: ["LUTKit"])
    ]
)
