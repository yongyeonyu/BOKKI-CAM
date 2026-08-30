// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CameraLUTKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "CameraLUTCore", targets: ["CameraLUTCore"]),
        .library(name: "CameraLUTRender", targets: ["CameraLUTRender"])
    ],
    dependencies: [.package(path: "../CameraContracts")],
    targets: [
        .target(
            name: "CameraLUTCore",
            dependencies: [.product(name: "CameraContracts", package: "CameraContracts")]
        ),
        .target(
            name: "CameraLUTRender",
            dependencies: [
                "CameraLUTCore",
                .product(name: "CameraContracts", package: "CameraContracts")
            ]
        ),
        .testTarget(name: "CameraLUTCoreTests", dependencies: ["CameraLUTCore"]),
        .testTarget(
            name: "CameraLUTRenderTests",
            dependencies: [
                "CameraLUTCore",
                "CameraLUTRender",
                .product(name: "CameraContracts", package: "CameraContracts")
            ]
        )
    ]
)
