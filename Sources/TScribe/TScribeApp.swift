import AppKit
import SwiftUI
import TScribeKarna

@main
struct TScribeApp: App {
    @NSApplicationDelegateAdaptor(Appdelegat.self) private var delegat

    var body: some Scene {
        MenuBarExtra {
            Meny(tillstand: delegat.tillstand, underhall: delegat.tillstand.underhall)
        } label: {
            Etikett(tillstand: delegat.tillstand)
        }
        .menuBarExtraStyle(.menu)

        Settings {
            Installningsfonster(tillstand: delegat.tillstand, underhall: delegat.tillstand.underhall)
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

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { tillstand.hantera(url) }
    }

    /// Frågar först om en inspelning pågår, och stänger då filen ordentligt innan appen går ner (7.4).
    /// I provläge visas ingen fråga.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if avslutAvklarat { return .terminateNow }
        let spelarIn = tillstand.spelarIn
        let jobb = tillstand.antalJobb
        // Texterna i 7.4; en inspelning eller transkribering väger tyngre än en uppdatering.
        guard let fraga = Underhallsregler.avslutsfraga(spelarIn: spelarIn, jobb: jobb, whisperArbetar: tillstand.underhall.whisperSteg != nil,
                                                        appUppdateras: tillstand.underhall.appUppdateras)
        else { return .terminateNow }
        if tillstand.provlage == nil {
            let ruta = NSAlert()
            ruta.messageText = fraga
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
