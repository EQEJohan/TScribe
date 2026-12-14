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
        case .spelarIn:
            // Tillfällig rad i steg 3; ersätts av rubrikraden och Stoppa och transkribera… i steg 4 och 5.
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
