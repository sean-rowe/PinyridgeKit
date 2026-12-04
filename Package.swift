// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PinyridgeKit",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(name: "PinyridgeLicensing", targets: ["PinyridgeLicensing"]),
    ],
    targets: [
        .target(name: "PinyridgeLicensing"),
        .testTarget(name: "PinyridgeLicensingTests", dependencies: ["PinyridgeLicensing"]),
    ]
)
