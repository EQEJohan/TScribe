import Foundation

/// Vilket läge en inspelnings mapp är i, utifrån vilka filer som finns (avsnitt 9.1).
public enum Inspelningsmapp {
    public static let inspelning = "inspelning.mov"
    public static let ljud = "ljud.m4a"
    public static let ljud16k = "ljud-16k.wav"
    public static let transkriptText = "transkript.txt"
    public static let transkriptSrt = "transkript.srt"

    public enum Lage: Equatable, Sendable {
        /// Spelas in just nu, eller ligger i kön. Det vet bara appen, inte filerna.
        case pagaende
        /// Har `inspelning.mov`, eller `ljud.m4a` utan `transkript.txt`.
        case avbruten
        /// Har `transkript.txt` och ingen `inspelning.mov`.
        case klar
        /// Inget ljud alls.
        case tom
    }

    /// Mappens läge. `aktiva` är de mappar appen själv spelar in till eller har i kön.
    public static func lage(_ mapp: URL, aktiva: Set<URL> = [],
                            filhanterare: FileManager = .default) -> Lage {
        if aktiva.contains(where: { $0.standardizedFileURL.path == mapp.standardizedFileURL.path }) {
            return .pagaende
        }
        func finns(_ namn: String) -> Bool {
            filhanterare.fileExists(atPath: mapp.appendingPathComponent(namn).path)
        }
        if finns(inspelning) { return .avbruten }
        if finns(transkriptText) { return .klar }
        if finns(ljud) { return .avbruten }
        return .tom
    }

    /// De avbrutna mapparna direkt under `rot`, nyast först (efter när mappen skapades).
    public static func avbrutna(i rot: URL, aktiva: Set<URL> = [],
                                filhanterare: FileManager = .default) -> [URL] {
        let nycklar: [URLResourceKey] = [.isDirectoryKey, .creationDateKey]
        guard let innehall = try? filhanterare.contentsOfDirectory(
            at: rot, includingPropertiesForKeys: nycklar, options: [.skipsHiddenFiles]) else { return [] }
        let mappar = innehall.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                && lage($0, aktiva: aktiva, filhanterare: filhanterare) == .avbruten
        }
        func skapad(_ u: URL) -> Date {
            (try? u.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
        }
        return mappar.sorted { skapad($0) > skapad($1) }
    }
}
