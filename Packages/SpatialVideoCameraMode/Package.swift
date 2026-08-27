// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SpatialVideoCameraMode",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "SpatialVideoCameraMode", targets: ["SpatialVideoCameraMode"])],
    dependencies: [.package(path: "../CameraContracts")],
    targets: [
        .target(name: "SpatialVideoCameraMode", dependencies: ["CameraContracts"]),
        .testTarget(name: "SpatialVideoCameraModeTests", dependencies: ["SpatialVideoCameraMode"])
    ]
)
