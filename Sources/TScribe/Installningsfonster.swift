import AppKit
import SwiftUI
import TScribeKarna

/// Inställningsfönstret (9.4). Statusraderna för whisper-versionen och appens version, och knappen
/// `Sök efter uppdateringar nu`, kommer med uppdateringarna i steg 17–20.
struct Installningsfonster: View {
    @ObservedObject var tillstand: Apptillstand
    @ObservedObject var underhall: Underhall
    @State private var valtBolag: String?
    @State private var ordlista = ""
    @State private var fragaTaBort = false
    @State private var laggerTill = false
    @State private var nyttNamn = ""

    var body: some View {
        Form {
            Section {
                Picker("App att spela in", selection: Binding(get: { tillstand.paketID },
                                                              set: { tillstand.valjApp($0) })) {
                    ForEach(Appval.lista(vald: tillstand.paketID), id: \.self) { id in
                        Text(Appnamn.namn(id)).tag(id)
                    }
                }
                .disabled(tillstand.spelarIn)   // valet av app är låst under inspelning (7.2)
                Text("Allt ljud från appen spelas in, inte en enskild flik.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Ordlistor") { ordlistor }

            Section { statusrader }
        }
        .formStyle(.grouped)
        .frame(width: 560)
        .onAppear {
            // Appen saknar Dock-ikon; utan aktivering kan fönstret hamna bakom andra (9.4).
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.async { NSApp.windows.first { $0.title == "Inställningar" }?.orderFrontRegardless() }
        }
        .navigationTitle("Inställningar")
    }

    // MARK: Ordlistor

    private var bolag: [String] { _ = tillstand.registerAndrat; return tillstand.register.namnSenastForst }

    @ViewBuilder private var ordlistor: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                if bolag.isEmpty {
                    Text("Inga bolag ännu. De läggs till när du väljer ett bolag vid stopp.")
                        .foregroundStyle(.secondary)
                        .frame(width: 180, height: 160, alignment: .topLeading)
                } else {
                    List(bolag, id: \.self, selection: $valtBolag) { Text($0) }
                        .frame(width: 180, height: 160)
                }
                HStack {
                    Button("Lägg till bolag…") { nyttNamn = ""; laggerTill = true }
                    Button("Ta bort") { fragaTaBort = true }.disabled(valtBolag == nil)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                TextEditor(text: Binding(get: { ordlista },
                                         set: { ordlista = String($0.prefix(Ordlista.maxTecken)); sparaOrdlista() }))
                    .font(.body)
                    .frame(height: 130)
                    .disabled(valtBolag == nil)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(.separator))
                HStack(alignment: .top) {
                    Text("Namn och facktermer, skilda av komma. Skickas med till modellen när bolaget väljs vid stopp.")
                    Spacer()
                    Text("\(ordlista.count) av \(Ordlista.maxTecken) tecken")
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onChange(of: valtBolag) { _, nytt in
            ordlista = nytt.flatMap { tillstand.register.hitta($0)?.ordlista } ?? ""
        }
        .alert("Ta bort \(valtBolag ?? "") och dess ordlista?", isPresented: $fragaTaBort) {
            Button("Ta bort", role: .destructive) {
                if let v = valtBolag { tillstand.taBortBolag(v) }
                valtBolag = nil
            }
            Button("Avbryt", role: .cancel) {}
        }
        .alert("Lägg till bolag", isPresented: $laggerTill) {
            TextField("Bolagets namn", text: $nyttNamn)
            Button("Lägg till") { valtBolag = tillstand.laggTillBolag(nyttNamn) }
            Button("Avbryt", role: .cancel) {}
        }
    }

    private func sparaOrdlista() {
        guard let valtBolag else { return }
        tillstand.andraOrdlista(valtBolag, till: ordlista)
    }

    // MARK: Statusrader

    @ViewBuilder private var statusrader: some View {
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            VStack(alignment: .leading, spacing: 8) {
                modellrad(.svenska, "Svenska (KB-Whisper large)")
                modellrad(.engelska, "Engelska (Whisper large-v3)")
                if let w = Installningar.whisperProgram() {
                    Text("whisper-cli: \(w.path)")
                } else {
                    Text("whisper-cli saknas. Installera med: brew install whisper-cpp")
                }
                HStack {
                    let tillaten = CGPreflightScreenCaptureAccess()
                    Text("Behörighet att spela in ljud: \(tillaten ? "tillåten" : "inte tillåten")")
                    if !tillaten {
                        Spacer()
                        Button("Öppna Systeminställningar") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                        }
                    }
                }
                // Statusrad 5 (9.4).
                HStack {
                    Text(underhall.whisperStatusrad())
                    if underhall.whisperUtfall == "underkand" {
                        Spacer()
                        Button("Kontrollera igen") { underhall.kontrolleraWhisperIgen() }
                            .disabled(underhall.nagotPagar)
                    } else if underhall.whisperTillganglig != nil {
                        Spacer()
                        Button("Uppdatera") { underhall.uppdateraWhisper() }
                            .disabled(underhall.nagotPagar)
                    }
                }
                // Statusrad 6 (9.4).
                HStack {
                    Text(underhall.statusrad())
                    if underhall.appTillganglig != nil && !underhall.version.egnaAndringar {
                        Spacer()
                        Button("Uppdatera") { underhall.uppdateraApp() }
                            .disabled(underhall.nagotPagar)
                    }
                }
                Button("Sök efter uppdateringar nu") {
                    Task { await underhall.kontrolleraAlla() }
                }
                .disabled(underhall.nagotPagar || underhall.kontrollerar)
            }
        }
    }

    @ViewBuilder private func modellrad(_ m: Modell, _ namn: String) -> some View {
        HStack {
            Text("\(namn): \(m.finns() ? "hämtad" : "inte hämtad")")
            if !m.finns() {
                Spacer()
                Button("Hämta") { Task { await tillstand.hamtaModell(sprak: m.sprak) } }
                    .disabled(tillstand.hamtning != nil)
            }
        }
    }
}

/// Listan i väljaren `App att spela in` (9.4): de installerade webbläsarna, sedan övriga appar som
/// är igång och har fönster. Det valda paket-id:t finns alltid med.
enum Appval {
    static let webblasare = ["com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox",
                             "com.microsoft.edgemac", "company.thebrowser.Browser", "com.brave.Browser"]

    @MainActor
    static func lista(vald: String) -> [String] {
        let installerade = webblasare.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
        let egen = Bundle.main.bundleIdentifier
        let fonster = Set((CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                           as? [[String: Any]] ?? []).compactMap { $0[kCGWindowOwnerPID as String] as? pid_t })
        let ovriga = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && fonster.contains($0.processIdentifier) }
            .compactMap(\.bundleIdentifier)
            .filter { !installerade.contains($0) && $0 != egen }
            .sorted { Appnamn.namn($0).localizedCaseInsensitiveCompare(Appnamn.namn($1)) == .orderedAscending }
        var alla = installerade + ovriga
        if !alla.contains(vald) { alla.insert(vald, at: 0) }
        var sett = Set<String>()
        return alla.filter { sett.insert($0).inserted }
    }
}
