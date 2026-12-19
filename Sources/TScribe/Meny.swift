import AppKit
import SwiftUI
import TScribeKarna

/// Menyn (7.2). I steg 3: Spela in startar, en tillfällig rad Stoppa stänger filen. Avsluta fungerar.
/// Menystilen bygger om innehållet varje gång menyn öppnas.
struct Meny: View {
    @ObservedObject var tillstand: Apptillstand
    @ObservedObject var underhall: Underhall

    var body: some View {
        // Inspelningsdelen
        switch tillstand.inspelning {
        case .vilar:
            Button("Spela in från \(Appnamn.namn(tillstand.paketID))") {
                Task { await tillstand.spelaIn(paketID: tillstand.paketID) }
            }
        case .startar, .stoppar:
            Button("Spela in från \(Appnamn.namn(tillstand.paketID))") {}
                .disabled(true)
        case let .spelarIn(_, start):
            let app = Appnamn.namn(tillstand.paketID)
            let _ = tillstand.tick
            Text("Spelar in från \(app) – \(Tidstext.langd(Date().timeIntervalSince(start)))")
            if tillstand.tyst {
                Label("Inget ljud från \(app) de senaste 20 sekunderna", systemImage: "exclamationmark.triangle")
            }
            Button("Stoppa och transkribera…") {
                tillstand.visaStoppdialog()
            }
        }

        // Ködelen (7.2).
        if tillstand.jobb == nil, underhall.whisperSteg != nil, let forsta = tillstand.ko.vantande.first {
            Text("Väntar på att whisper uppdateras – \(Apptillstand.Jobb.namn(forsta.mapp))")
        }
        if let j = tillstand.jobb {
            switch j.steg {
            case .hamtarModell: EmptyView()   // visas av hämtningsraden nedan
            case .forbereder: Text("Förbereder \(j.namn)…")
            case let .transkriberar(procent):
                Text(procent.map { "Transkriberar \(j.namn) – \($0) %" } ?? "Transkriberar \(j.namn)")
            }
        }
        if let h = tillstand.hamtning {
            Text("Hämtar språkmodellen – \(Gigabyte.text(h.mottaget)) av \(h.totalt > 0 ? Gigabyte.text(h.totalt) : h.modell.storlekText.replacingOccurrences(of: " GB", with: "")) GB")
        }
        if tillstand.antalVantande > 0 {
            Text(tillstand.antalVantande == 1 ? "I kö: 1 inspelning" : "I kö: \(tillstand.antalVantande) inspelningar")
        }
        if let j = tillstand.jobb {
            if case .hamtarModell = j.steg {
                Button("Avbryt hämtningen") { tillstand.avbrytJobb() }
            } else {
                Button("Avbryt transkriberingen") { tillstand.avbrytJobb() }
            }
        } else if tillstand.hamtning != nil {
            Button("Avbryt hämtningen") { tillstand.avbrytHamtning() }
        }
        if tillstand.antalVantande > 0 {
            Button("Avbryt alla transkriberingar") { tillstand.avbrytAllaJobb() }
        }

        // Underhållsdelen (7.2): bara när det finns något att uppdatera eller en uppdatering körs.
        let whisperRad = Underhallsregler.whisperRad(installerad: underhall.whisperInstallerad,
                                                     tillganglig: underhall.whisperTillganglig,
                                                     last: underhall.whisperLast, nagotPagar: underhall.nagotPagar)
        let appRad = Underhallsregler.appRad(tillganglig: underhall.appTillganglig?.datum, nagotPagar: underhall.nagotPagar)
        let whisperTrasig = underhall.whisperUtfall == "underkand" && underhall.whisperSteg == nil
        if underhall.whisperSteg != nil || whisperRad != nil || whisperTrasig || underhall.appUppdateras || appRad != nil {
            Divider()
        }
        switch underhall.whisperSteg {
        case .uppdaterar?: Text("Uppdaterar whisper till \(underhall.whisperMal ?? "ny version")…")
        case .kontrollerar?: Text("Kontrollerar whisper \(underhall.whisperMal ?? underhall.whisperInstallerad ?? "")…")
        case nil:
            if whisperTrasig {
                Label("whisper fungerar inte – se Inställningar", systemImage: "exclamationmark.triangle")
            }
            if let whisperRad {
                Button(whisperRad) { underhall.uppdateraWhisper() }
                    .disabled(underhall.nagotPagar)
            }
        }
        if underhall.appUppdateras {
            Text("Uppdaterar TScribe – appen startar om när det är klart")
        } else if let appRad {
            Button(appRad) { underhall.uppdateraApp() }
                .disabled(underhall.nagotPagar)
        }

        // Den fasta delen
        // Grå om inget finns, eller om filen inte längre finns (7.2, avsnitt 8).
        let senaste = tillstand.senastKlar.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        Button("Senaste transkript") {
            if let senaste { NSWorkspace.shared.open(senaste) }
        }
        .disabled(senaste == nil)
        ForEach(tillstand.avbrutnaIMenyn, id: \.self) { mapp in
            Button("Transkribera avbruten inspelning (\(Datumtext.kort(Apptillstand.skapad(mapp))))") {
                tillstand.visaAvbrutenDialog(mapp)
            }
        }
        let modell = Modell.forSprak(tillstand.sprak)
        if !modell.finns() && tillstand.hamtning == nil {
            Button("Hämta språkmodellen för \(modell.sprak == "en" ? "engelska" : "svenska") (\(modell.storlekText))") {
                Task { await tillstand.hamtaModell(sprak: modell.sprak) }
            }
        }
        Divider()
        Menu("Språk") {
            Toggle("Svenska", isOn: Binding(get: { tillstand.sprak != "en" }, set: { if $0 { tillstand.valjSprak("sv") } }))
            Toggle("Engelska", isOn: Binding(get: { tillstand.sprak == "en" }, set: { if $0 { tillstand.valjSprak("en") } }))
        }
        SettingsLink { Text("Inställningar…") }
        Divider()
        Button("Avsluta TScribe") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

/// Gigabyte med en decimal och decimalkomma, som i menyn (7.2): 1,2.
enum Gigabyte {
    static func text(_ byte: Int64) -> String {
        String(format: "%.1f", Double(byte) / 1_000_000_000).replacingOccurrences(of: ".", with: ",")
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
