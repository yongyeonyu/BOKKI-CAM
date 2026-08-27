// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PhotoCameraMode",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "PhotoCameraMode", targets: ["PhotoCameraMode"])],
    dependencies: [.package(path: "../CameraContracts")],
    targets: [
        .target(name: "PhotoCameraMode", dependencies: ["CameraContracts"]),
        .testTarget(name: "PhotoCameraModeTests", dependencies: ["PhotoCameraMode"])
    ]
)
