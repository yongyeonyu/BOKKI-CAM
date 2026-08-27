// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SpatialPhotoCameraMode",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "SpatialPhotoCameraMode", targets: ["SpatialPhotoCameraMode"])],
    dependencies: [.package(path: "../CameraContracts")],
    targets: [
        .target(name: "SpatialPhotoCameraMode", dependencies: ["CameraContracts"]),
        .testTarget(name: "SpatialPhotoCameraModeTests", dependencies: ["SpatialPhotoCameraMode"])
    ]
)
