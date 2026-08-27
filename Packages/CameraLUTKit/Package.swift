// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CameraLUTKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "CameraLUTCore", targets: ["CameraLUTCore"])],
    dependencies: [.package(path: "../CameraContracts")],
    targets: [
        .target(
            name: "CameraLUTCore",
            dependencies: [.product(name: "CameraContracts", package: "CameraContracts")]
        ),
        .testTarget(name: "CameraLUTCoreTests", dependencies: ["CameraLUTCore"])
    ]
)
