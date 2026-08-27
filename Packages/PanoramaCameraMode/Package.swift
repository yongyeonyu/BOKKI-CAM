// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "PanoramaCameraMode", platforms: [.iOS(.v26), .macOS(.v26)], products: [.library(name: "PanoramaCameraMode", targets: ["PanoramaCameraMode"])], dependencies: [.package(path: "../CameraContracts")], targets: [.target(name: "PanoramaCameraMode", dependencies: ["CameraContracts"]), .testTarget(name: "PanoramaCameraModeTests", dependencies: ["PanoramaCameraMode"])])
