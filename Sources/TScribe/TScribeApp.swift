import AppKit
import SwiftUI
import TScribeKarna

@main
struct TScribeApp: App {
    @NSApplicationDelegateAdaptor(Appdelegat.self) private var delegat

    var body: some Scene {
        MenuBarExtra {
            Meny(tillstand: delegat.tillstand)
        } label: {
            Etikett(tillstand: delegat.tillstand)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            Installningsfonster(tillstand: delegat.tillstand)
        }
    }
}

/// Tar emot URL-kommandon och avslut. Äger appens tillstånd.
@MainActor
final class Appdelegat: NSObject, NSApplicationDelegate {
    let tillstand = Apptillstand(provlage: Provlage.franArgument())
    private var avslutAvklarat = false

    /// Den whisper-process som körs avslutas, och dess halvfärdiga utfiler tas bort (7.4).
    func applicationWillTerminate(_ notification: Notification) {
        tillstand.vidAvslut()
    }

    /// Texterna i 7.4.
    static func avslutsfraga(spelarIn: Bool, jobb: Int) -> String {
        switch (spelarIn, jobb) {
        case (true, 0): return "En inspelning pågår. Om du avslutar sparas ljudet, men det transkriberas inte nu."
        case (true, 1): return "En inspelning pågår och en transkribering är inte klar. Om du avslutar sparas ljudet, men inget av det transkriberas nu."
        case (true, _): return "En inspelning pågår och \(jobb) transkriberingar är inte klara. Om du avslutar sparas ljudet, men inget av det transkriberas nu."
        case (false, 1): return "En transkribering pågår. Om du avslutar får du starta den igen från menyn."
        default: return "\(jobb) transkriberingar är inte klara. Om du avslutar får du starta dem igen från menyn."
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { tillstand.hantera(url) }
    }

    /// Frågar först om en inspelning pågår, och stänger då filen ordentligt innan appen går ner (7.4).
    /// I provläge visas ingen fråga.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if avslutAvklarat { return .terminateNow }
        let spelarIn = tillstand.spelarIn
        let jobb = tillstand.antalJobb
        guard spelarIn || jobb > 0 else { return .terminateNow }
        if tillstand.provlage == nil {
            let ruta = NSAlert()
            ruta.messageText = Self.avslutsfraga(spelarIn: spelarIn, jobb: jobb)
            ruta.addButton(withTitle: "Avsluta")
            ruta.addButton(withTitle: "Fortsätt")
            NSApp.activate(ignoringOtherApps: true)
            guard ruta.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        }
        guard spelarIn else { return .terminateNow }   // kön avbryts i applicationWillTerminate
        Task {
            await tillstand.avslutas()
            avslutAvklarat = true
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

/// Ikonen i menyraden (7.1): röd prick under inspelning, timglas när något hämtas eller bearbetas utan inspelning.
struct Etikett: View {
    @ObservedObject var tillstand: Apptillstand

    var body: some View {
        if case .spelarIn = tillstand.inspelning {
            Image(nsImage: Ikon.spelarIn)
        } else if tillstand.hamtning != nil || tillstand.antalJobb > 0 {
            Image(systemName: "hourglass")
        } else {
            Image(nsImage: Ikon.vilar)
        }
    }
}
