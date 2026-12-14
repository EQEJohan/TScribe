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
        // Hjälpprogram för KraschTest och kedjeprovet (14.2).
        .executableTarget(name: "TScribeSkrivprov", dependencies: ["TScribeKarna"]),
        // Spelarappen för kedjeprovet (14.3).
        .executableTarget(name: "TScribeSpelare"),
        .testTarget(name: "TScribeKarnaTests", dependencies: ["TScribeKarna", "TScribeSkrivprov"]),
    ],
    swiftLanguageModes: [.v5]
)
