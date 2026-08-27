// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "DualAspectCameraMode", platforms: [.iOS(.v26), .macOS(.v26)], products: [.library(name: "DualAspectCameraMode", targets: ["DualAspectCameraMode"])], dependencies: [.package(path: "../CameraContracts"), .package(path: "../CameraOverlayKit")], targets: [.target(name: "DualAspectCameraMode", dependencies: ["CameraContracts", .product(name: "CameraOverlayCore", package: "CameraOverlayKit")]), .testTarget(name: "DualAspectCameraModeTests", dependencies: ["DualAspectCameraMode"])])
