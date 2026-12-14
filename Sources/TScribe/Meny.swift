import AppKit
import SwiftUI

/// Menyn i viloläge (7.2). I steg 1 gör bara Avsluta TScribe något.
/// Menystilen bygger om innehållet varje gång menyn öppnas.
struct Meny: View {
    private let appnamn = "Safari"   // Hämtas från den valda appen i steg 12.

    var body: some View {
        // Inspelningsdelen
        Button("Spela in från \(appnamn)") {}

        // Den fasta delen
        Button("Senaste transkript") {}
            .disabled(true)
        if !Platser.modellFinns(sprak: sprak) {
            Button("Hämta språkmodellen för \(sprak == "en" ? "engelska (2,9 GB)" : "svenska (3,1 GB)")") {}
        }
        Divider()
        Menu("Språk") {
            Toggle("Svenska", isOn: .constant(sprak != "en"))
            Toggle("Engelska", isOn: .constant(sprak == "en"))
        }
        Button("Inställningar…") {}
        Divider()
        Button("Avsluta TScribe") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    private var sprak: String {
        UserDefaults.standard.string(forKey: "sprak") ?? "sv"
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
