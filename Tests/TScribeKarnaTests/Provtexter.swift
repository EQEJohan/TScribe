import Foundation

/// Provtexterna i 14.1. Texterna ligger som vanlig text i Tests/Provtexter/, så att
/// skript/kedjeprov.sh kan läsa samma facit (se Avvikelser, steg 3).
enum Provtexter {
    static let mapp = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Provtexter", isDirectory: true)

    static func text(_ namn: String) throws -> String {
        try String(contentsOf: mapp.appendingPathComponent("\(namn).txt"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static var svenskaA: String { get throws { try text("sv-a") } }
    static var svenskaB: String { get throws { try text("sv-b") } }
    static var engelska: String { get throws { try text("en") } }

    /// Skapar ett klipp med say (14.1). Röster: Alva för svenska, Samantha för engelska.
    static func klipp(_ namn: String, rost: String, i mapp: URL) throws -> URL {
        let ut = mapp.appendingPathComponent("klipp-\(namn).aiff")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        p.arguments = ["-v", rost, "-o", ut.path, try text(namn)]
        try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw NSError(domain: "say", code: Int(p.terminationStatus)) }
        return ut
    }
}
