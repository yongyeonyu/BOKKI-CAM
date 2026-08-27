// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CameraContracts",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "CameraContracts", targets: ["CameraContracts"])],
    targets: [
        .target(name: "CameraContracts"),
        .testTarget(name: "CameraContractsTests", dependencies: ["CameraContracts"])
    ]
)
