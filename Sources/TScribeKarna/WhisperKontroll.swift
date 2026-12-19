import Foundation

/// Kontrollen efter en uppdatering av whisper (6.7): finns flaggorna, och går en riktig körning igenom?
public enum WhisperKontroll {
    /// De långa namnen på flaggorna i 6.3. `--max-context` kom till i steg 14 (`-mc`).
    public static let flaggor = ["--model", "--file", "--language", "--threads", "--beam-size", "--best-of",
                                 "--output-txt", "--output-srt", "--output-file", "--print-progress",
                                 "--max-context", "--prompt", "--carry-initial-prompt"]

    public enum Hjalp: Sendable, Equatable {
        case godkand
        /// Bara `--carry-initial-prompt` saknas.
        case utanCarry
        case underkand(saknas: [String])
    }

    /// Del 1: hjälptexten (stderr) och avslutskoden från `whisper-cli --help`.
    public static func tolkaHjalp(_ text: String, avslutskod: Int32) -> Hjalp {
        if avslutskod != 0 || text.contains("error: unknown argument") { return .underkand(saknas: []) }
        let saknas = flaggor.filter { !text.contains($0) }
        if saknas.isEmpty { return .godkand }
        if saknas == ["--carry-initial-prompt"] { return .utanCarry }
        return .underkand(saknas: saknas)
    }

    /// Del 2: en riktig körning är godkänd när avslutskoden är 0, stderr inte har `error: unknown argument`,
    /// båda utfilerna finns och texten inte är tom.
    public static func korningGodkand(avslutskod: Int32, stderr: String, txt: URL, srt: URL) -> Bool {
        guard avslutskod == 0, !stderr.contains("error: unknown argument"),
              FileManager.default.fileExists(atPath: srt.path),
              let t = try? String(contentsOf: txt, encoding: .utf8) else { return false }
        return !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Utfallen i tabellen i 6.7, som värdet `whisper.kontroll` i tillståndsfilen (14.3).
    public enum Utfall: String, Sendable, Equatable {
        case godkand, godkandUtanCarry, reserv, underkand
    }

    /// Tabellen i 6.7: den nya versionens del 1 och del 2, och om den gamla klarar samma kontroll
    /// (nil när den gamla inte finns kvar).
    public static func utfall(hjalp: Hjalp, korning: Bool, gammalGodkand: Bool?) -> Utfall {
        switch (hjalp, korning) {
        case (.godkand, true): return .godkand
        case (.utanCarry, true): return .godkandUtanCarry
        default: return gammalGodkand == true ? .reserv : .underkand
        }
    }
}
