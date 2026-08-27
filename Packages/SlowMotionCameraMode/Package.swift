// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "SlowMotionCameraMode", platforms: [.iOS(.v26), .macOS(.v26)], products: [.library(name: "SlowMotionCameraMode", targets: ["SlowMotionCameraMode"])], dependencies: [.package(path: "../CameraContracts")], targets: [.target(name: "SlowMotionCameraMode", dependencies: ["CameraContracts"]), .testTarget(name: "SlowMotionCameraModeTests", dependencies: ["SlowMotionCameraMode"])])
