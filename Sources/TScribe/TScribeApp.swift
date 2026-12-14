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
    }
}

/// Tar emot URL-kommandon och avslut. Äger appens tillstånd.
@MainActor
final class Appdelegat: NSObject, NSApplicationDelegate {
    let tillstand = Apptillstand(provlage: Provlage.franArgument())
    private var avslutAvklarat = false

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { tillstand.hantera(url) }
    }

    /// Frågar först om en inspelning pågår, och stänger då filen ordentligt innan appen går ner (7.4).
    /// I provläge visas ingen fråga.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if avslutAvklarat { return .terminateNow }
        guard case .spelarIn = tillstand.inspelning else { return .terminateNow }
        if tillstand.provlage == nil {
            let ruta = NSAlert()
            ruta.messageText = "En inspelning pågår. Om du avslutar sparas ljudet, men det transkriberas inte nu."
            ruta.addButton(withTitle: "Avsluta")
            ruta.addButton(withTitle: "Fortsätt")
            NSApp.activate(ignoringOtherApps: true)
            guard ruta.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        }
        Task {
            await tillstand.avslutas()
            avslutAvklarat = true
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

/// Ikonen i menyraden (7.1). Timglaset kommer i steg 14.
struct Etikett: View {
    @ObservedObject var tillstand: Apptillstand

    var body: some View {
        switch tillstand.inspelning {
        case .spelarIn: Image(nsImage: Ikon.spelarIn)
        default: Image(nsImage: Ikon.vilar)
        }
    }
}
