// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "CreatorCameraMode", platforms: [.iOS(.v26), .macOS(.v26)], products: [.library(name: "CreatorCameraMode", targets: ["CreatorCameraMode"])], dependencies: [.package(path: "../CameraContracts")], targets: [.target(name: "CreatorCameraMode", dependencies: ["CameraContracts"]), .testTarget(name: "CreatorCameraModeTests", dependencies: ["CreatorCameraMode"])])
