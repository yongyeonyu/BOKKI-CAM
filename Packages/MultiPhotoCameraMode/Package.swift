// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "MultiPhotoCameraMode", platforms: [.iOS(.v26), .macOS(.v26)], products: [.library(name: "MultiPhotoCameraMode", targets: ["MultiPhotoCameraMode"])], dependencies: [.package(path: "../CameraContracts")], targets: [.target(name: "MultiPhotoCameraMode", dependencies: ["CameraContracts"]), .testTarget(name: "MultiPhotoCameraModeTests", dependencies: ["MultiPhotoCameraMode"])])
