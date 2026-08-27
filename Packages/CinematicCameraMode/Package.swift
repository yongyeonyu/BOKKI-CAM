// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "CinematicCameraMode", platforms: [.iOS(.v26), .macOS(.v26)], products: [.library(name: "CinematicCameraMode", targets: ["CinematicCameraMode"])], dependencies: [.package(path: "../CameraContracts")], targets: [.target(name: "CinematicCameraMode", dependencies: ["CameraContracts"]), .testTarget(name: "CinematicCameraModeTests", dependencies: ["CinematicCameraMode"])])
