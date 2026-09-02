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
        .library(name: "CameraUI", targets: ["CameraUI"]),
        .library(name: "SensorEngine", targets: ["SensorEngine"]),
        .library(name: "CameraHardwareKit", targets: ["CameraHardwareKit"]),
        .library(name: "DeviceHealthKit", targets: ["DeviceHealthKit"]),
        .library(name: "CameraRuntimeKit", targets: ["CameraSessionRuntime"]),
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
            dependencies: [
                "CameraCore",
                "DeviceHealthKit",
                "ImagePipeline",
                "LUTKit",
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
                .linkedFramework("CoreVideo"),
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
