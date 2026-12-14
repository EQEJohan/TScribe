import AVFoundation

/// Vid stopp: `inspelning.mov` packas om till `ljud.m4a` utan omkodning (3.3).
/// När `ljud.m4a` finns och har samma längd som källan (±1 sekund) tas `inspelning.mov` bort.
public enum Ompackare {
    public enum Fel: Error, Equatable {
        case kallanSaknas
        case exportMisslyckades(String)
        case langdenStammerInte(kalla: Double, m4a: Double)
    }

    public struct Resultat: Sendable {
        public let m4a: URL
        public let kodadesOm: Bool
        public let langd: Double
    }

    /// Packar om `<mapp>/inspelning.mov` till `<mapp>/ljud.m4a`. Misslyckas genomsläppet prövas
    /// förinställningen AVAssetExportPresetAppleM4A, som kodar om. Vid fel ligger `inspelning.mov` kvar.
    public static func packaOm(mapp: URL) async throws -> Resultat {
        let kalla = mapp.appendingPathComponent(Inspelningsmapp.inspelning)
        let m4a = mapp.appendingPathComponent(Inspelningsmapp.ljud)
        guard FileManager.default.fileExists(atPath: kalla.path) else { throw Fel.kallanSaknas }
        let tillgang = AVURLAsset(url: kalla)
        let kallansLangd = try await tillgang.load(.duration).seconds

        var kodadesOm = false
        do {
            try await exportera(tillgang, till: m4a, forinstallning: AVAssetExportPresetPassthrough)
        } catch {
            Logg.skriv("Genomsläpp till m4a misslyckades (\(error)); kodar om med AppleM4A")
            try await exportera(tillgang, till: m4a, forinstallning: AVAssetExportPresetAppleM4A)
            kodadesOm = true
        }
        let langd = try await AVURLAsset(url: m4a).load(.duration).seconds
        guard abs(langd - kallansLangd) <= 1 else {
            try? FileManager.default.removeItem(at: m4a)
            throw Fel.langdenStammerInte(kalla: kallansLangd, m4a: langd)
        }
        try FileManager.default.removeItem(at: kalla)
        return Resultat(m4a: m4a, kodadesOm: kodadesOm, langd: langd)
    }

    private static func exportera(_ tillgang: AVAsset, till ut: URL, forinstallning: String) async throws {
        try? FileManager.default.removeItem(at: ut)
        guard let session = AVAssetExportSession(asset: tillgang, presetName: forinstallning) else {
            throw Fel.exportMisslyckades("ingen exportsession för \(forinstallning)")
        }
        session.outputURL = ut
        session.outputFileType = .m4a
        nonisolated(unsafe) let s = session
        await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
            s.exportAsynchronously { k.resume() }
        }
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: ut)
            throw Fel.exportMisslyckades(session.error.map { "\($0)" } ?? "status \(session.status.rawValue)")
        }
    }
}
