// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "VideoCameraMode",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "VideoCameraMode", targets: ["VideoCameraMode"])],
    dependencies: [.package(path: "../CameraContracts")],
    targets: [
        .target(name: "VideoCameraMode", dependencies: ["CameraContracts"]),
        .testTarget(name: "VideoCameraModeTests", dependencies: ["VideoCameraMode"])
    ]
)
