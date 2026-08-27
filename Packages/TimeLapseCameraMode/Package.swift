// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "TimeLapseCameraMode", platforms: [.iOS(.v26), .macOS(.v26)], products: [.library(name: "TimeLapseCameraMode", targets: ["TimeLapseCameraMode"])], dependencies: [.package(path: "../CameraContracts")], targets: [.target(name: "TimeLapseCameraMode", dependencies: ["CameraContracts"]), .testTarget(name: "TimeLapseCameraModeTests", dependencies: ["TimeLapseCameraMode"])])
