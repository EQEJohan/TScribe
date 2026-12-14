// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "TScribe",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "TScribeKarna"),
        .testTarget(name: "TScribeKarnaTests", dependencies: ["TScribeKarna"]),
    ]
)
