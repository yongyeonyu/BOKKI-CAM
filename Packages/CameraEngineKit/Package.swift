// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CameraEngineKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "CameraEngineCore", targets: ["CameraEngineCore"])],
    dependencies: [.package(path: "../CameraContracts")],
    targets: [
        .target(
            name: "CameraEngineCore",
            dependencies: [.product(name: "CameraContracts", package: "CameraContracts")],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "CameraEngineCoreTests",
            dependencies: ["CameraEngineCore"]
        )
    ]
)
