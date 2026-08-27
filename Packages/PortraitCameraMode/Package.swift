// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PortraitCameraMode",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "PortraitCameraMode", targets: ["PortraitCameraMode"])],
    dependencies: [.package(path: "../CameraContracts")],
    targets: [
        .target(name: "PortraitCameraMode", dependencies: ["CameraContracts"]),
        .testTarget(name: "PortraitCameraModeTests", dependencies: ["PortraitCameraMode"])
    ]
)
