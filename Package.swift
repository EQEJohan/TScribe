// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "TScribe",
    platforms: [.macOS(.v14)],
    targets: [
        // Allt utan gränssnitt och utan fångst; prövas med skript/test.sh.
        .target(name: "TScribeKarna"),
        // Appen. Byggs, signeras och startas alltid med skript/bygg.sh, aldrig med swift run.
        .executableTarget(name: "TScribe", dependencies: ["TScribeKarna"]),
        .testTarget(name: "TScribeKarnaTests", dependencies: ["TScribeKarna"]),
    ]
)
