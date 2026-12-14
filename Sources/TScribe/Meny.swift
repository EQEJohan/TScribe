import AppKit
import SwiftUI

/// Menyn (7.2). I steg 3: Spela in startar, en tillfällig rad Stoppa stänger filen. Avsluta fungerar.
/// Menystilen bygger om innehållet varje gång menyn öppnas.
struct Meny: View {
    @ObservedObject var tillstand: Apptillstand

    var body: some View {
        // Inspelningsdelen
        switch tillstand.inspelning {
        case .vilar:
            Button("Spela in från \(Appnamn.namn(Installningar.fangstPaketID))") {
                Task { await tillstand.spelaIn(paketID: Installningar.fangstPaketID) }
            }
        case .startar, .stoppar:
            Button("Spela in från \(Appnamn.namn(Installningar.fangstPaketID))") {}
                .disabled(true)
        case let .spelarIn(_, start):
            let app = Appnamn.namn(Installningar.fangstPaketID)
            let _ = tillstand.tick
            Text("Spelar in från \(app) – \(Tidstext.langd(Date().timeIntervalSince(start)))")
            if tillstand.tyst {
                Label("Inget ljud från \(app) de senaste 20 sekunderna", systemImage: "exclamationmark.triangle")
            }
            // Tillfällig rad; ersätts av Stoppa och transkribera… i steg 5.
            Button("Stoppa") {
                Task { await tillstand.stoppa() }
            }
        }

        // Den fasta delen
        Button("Senaste transkript") {}
            .disabled(true)
        if !Platser.modellFinns(sprak: Installningar.sprak) {
            Button("Hämta språkmodellen för \(Installningar.sprak == "en" ? "engelska (2,9 GB)" : "svenska (3,1 GB)")") {}
        }
        Divider()
        Menu("Språk") {
            Toggle("Svenska", isOn: .constant(Installningar.sprak != "en"))
            Toggle("Engelska", isOn: .constant(Installningar.sprak == "en"))
        }
        Button("Inställningar…") {}
        Divider()
        Button("Avsluta TScribe") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

/// Platserna i 9.2.
enum Platser {
    static var appstod: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TScribe", isDirectory: true)
    }
    static var modeller: URL { appstod.appendingPathComponent("Modeller", isDirectory: true) }

    static func modellFinns(sprak: String) -> Bool {
        let fil = sprak == "en" ? "whisper-large-v3.bin" : "kb-whisper-large.bin"
        return FileManager.default.fileExists(atPath: modeller.appendingPathComponent(fil).path)
    }
}

/// Tider i menyn (7.2): m.ss, över en timme h.mm.ss.
enum Tidstext {
    static func langd(_ sekunder: TimeInterval) -> String {
        let s = max(0, Int(sekunder))
        let (h, m, sek) = (s / 3600, (s % 3600) / 60, s % 60)
        return h > 0 ? String(format: "%d.%02d.%02d", h, m, sek) : String(format: "%d.%02d", m, sek)
    }
}
