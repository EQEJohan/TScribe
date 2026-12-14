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
            // Vilar: SF-symbolen waveform som mallbild (7.1). Röd prick och timglas kommer i steg 4 och 14.
            Image(systemName: "waveform")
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

    /// Stänger filen ordentligt innan appen går ner (7.4). Frågan vid Avsluta kommer i steg 5.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if avslutAvklarat { return .terminateNow }
        guard case .spelarIn = tillstand.inspelning else { return .terminateNow }
        Task {
            await tillstand.avslutas()
            avslutAvklarat = true
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
