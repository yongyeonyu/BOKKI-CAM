// swift-tools-version: 6.2
import PackageDescription
let package = Package(name: "DualVideoCameraMode", platforms: [.iOS(.v26), .macOS(.v26)], products: [.library(name: "DualVideoCameraMode", targets: ["DualVideoCameraMode"])], dependencies: [.package(path: "../CameraContracts")], targets: [.target(name: "DualVideoCameraMode", dependencies: ["CameraContracts"]), .testTarget(name: "DualVideoCameraModeTests", dependencies: ["DualVideoCameraMode"])])
