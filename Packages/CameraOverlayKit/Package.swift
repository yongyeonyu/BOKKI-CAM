// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CameraOverlayKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "CameraOverlayCore", targets: ["CameraOverlayCore"])],
    dependencies: [.package(path: "../CameraContracts")],
    targets: [
        .target(
            name: "CameraOverlayCore",
            dependencies: [.product(name: "CameraContracts", package: "CameraContracts")]
        ),
        .testTarget(
            name: "CameraOverlayCoreTests",
            dependencies: [
                "CameraOverlayCore",
                .product(name: "CameraContracts", package: "CameraContracts")
            ]
        )
    ]
)
