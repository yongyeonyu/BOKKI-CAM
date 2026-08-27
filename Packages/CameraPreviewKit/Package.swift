// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CameraPreviewKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "CameraPreviewCore", targets: ["CameraPreviewCore"])],
    dependencies: [.package(path: "../CameraContracts")],
    targets: [
        .target(
            name: "CameraPreviewCore",
            dependencies: [.product(name: "CameraContracts", package: "CameraContracts")]
        ),
        .testTarget(name: "CameraPreviewCoreTests", dependencies: ["CameraPreviewCore"])
    ]
)
