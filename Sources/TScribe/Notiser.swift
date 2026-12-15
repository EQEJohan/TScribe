import AppKit
import Foundation
import TScribeKarna
import UserNotifications

/// Notiserna i avsnitt 8. Texterna står ordagrant som i designen; appens namn och versioner fylls i.
///
/// I provläge skickas ingen notis till macOS: begäran skrivs bara i loggen, med rubrik och text,
/// så att kedjeprovet kan se den utan att ägaren får notiser under proven (Avvikelser, steg 10).
@MainActor
final class Notiser: NSObject, UNUserNotificationCenterDelegate {
    /// Det ett klick på notisen öppnar.
    enum Klick { case ingenting, fil(URL), mappIFinder(URL) }

    private let provlage: Bool

    init(provlage: Bool) {
        self.provlage = provlage
        super.init()
        guard !provlage else { return }
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        // Appen ber om lov vid första start; macOS frågar bara en gång (avsnitt 8).
        c.requestAuthorization(options: [.alert, .sound]) { tillatet, fel in
            Logg.skriv("Notiser: \(tillatet ? "tillåtna" : "inte tillåtna")\(fel.map { " (\($0))" } ?? "")")
        }
    }

    // MARK: Notiserna i avsnitt 8

    /// `<mappens namn> – 31 minuter`, med tillägget om ordlistan kortades (steg 11).
    func transkriptKlart(mapp: URL, txt: URL, sekunder: Double, ordlistanKortades: Bool = false) {
        var text = "\(mapp.lastPathComponent) – \(Self.minuter(sekunder))"
        if ordlistanKortades { text += ". Ordlistan var för lång, början kom inte med." }
        skicka(id: mapp.path, rubrik: "Transkriptet är klart", text: text, klick: .fil(txt))
    }

    func transkriberingenMisslyckades(mapp: URL) {
        skicka(id: mapp.path, rubrik: "Transkriberingen misslyckades",
               text: "Ljudet är sparat. Välj Transkribera avbruten inspelning i menyn för att försöka igen.",
               klick: .mappIFinder(mapp))
    }

    /// Orsaken står i avsnitt 11.
    func inspelningenStoppades(mapp: URL, orsak: String) {
        skicka(id: mapp.path, rubrik: "Inspelningen stoppades", text: orsak, klick: .mappIFinder(mapp))
    }

    func tystnad(app: String) {
        skicka(id: "tystnad", rubrik: "Inget ljud från \(app)",
               text: "Inspelningen fortsätter, men inget hörs. Kontrollera att sändningen spelas i \(app) och att fliken inte är tystad.",
               klick: .ingenting)
    }

    func avbrutenVidStart() {
        skicka(id: "avbruten", rubrik: "En avbruten inspelning finns kvar",
               text: "Välj Transkribera avbruten inspelning i menyn.", klick: .ingenting)
    }

    func modellenSaknas(storlek: String) {
        skicka(id: "modell", rubrik: "Språkmodellen behöver hämtas",
               text: "Välj Hämta språkmodellen i menyn. Det är \(storlek) och görs en gång.", klick: .ingenting)
    }

    /// Avsnitt 11: modellhämtningen misslyckades medan en inspelning väntade på den.
    func modellenKundeInteHamtas(mapp: URL) {
        skicka(id: mapp.path, rubrik: "Språkmodellen kunde inte hämtas",
               text: "Kontrollera nätverket. Ljudet är sparat; välj Transkribera avbruten inspelning för att försöka igen.",
               klick: .ingenting)
    }

    func whisperUppdaterat(version: String, utanBararPrompt: Bool) {
        skicka(id: "whisper", rubrik: "whisper är uppdaterat",
               text: utanBararPrompt
                   ? "Version \(version) är installerad. Ordlistan verkar bara i början av varje inspelning med den här versionen."
                   : "Version \(version) är installerad och kontrollerad.",
               klick: .ingenting)
    }

    func whisperFungerarInte(ny: String, gammal: String, logg: URL) {
        skicka(id: "whisper", rubrik: "whisper \(ny) fungerar inte med TScribe",
               text: "TScribe använder version \(gammal) tills vidare. Du behöver inte göra något.", klick: .fil(logg))
    }

    func whisperKundeInteUppdateras(version: String, logg: URL) {
        skicka(id: "whisper", rubrik: "whisper kunde inte uppdateras",
               text: "Version \(version) används som förut. Klicka för att se loggen.", klick: .fil(logg))
    }

    func appenUppdaterad(datum: String, commit: String) {
        skicka(id: "app", rubrik: "TScribe är uppdaterad", text: "Version från \(datum) (\(commit)).", klick: .ingenting)
    }

    func uppdateringenVantar() {
        skicka(id: "app", rubrik: "Uppdateringen av TScribe väntar",
               text: "En inspelning eller transkribering pågick när den nya versionen var färdigbyggd. Välj Uppdatera TScribe igen när den är klar.",
               klick: .ingenting)
    }

    /// Orsaken står i avsnitt 11.
    func appenKundeInteUppdateras(orsak: String, logg: URL) {
        skicka(id: "app", rubrik: "TScribe kunde inte uppdateras", text: orsak, klick: .fil(logg))
    }

    /// `31 minuter`; en minut i singular, under en halv minut räknas som en (Avvikelser, steg 10).
    nonisolated static func minuter(_ sekunder: Double) -> String {
        let m = max(1, Int((sekunder / 60).rounded()))
        return m == 1 ? "1 minut" : "\(m) minuter"
    }

    // MARK: Skicka och klick

    private func skicka(id: String, rubrik: String, text: String, klick: Klick) {
        Logg.skriv("Notis begärd: \(rubrik) / \(text)\(provlage ? " (provläge, visas inte)" : "")")
        guard !provlage else { return }
        let innehall = UNMutableNotificationContent()
        innehall.title = rubrik
        innehall.body = text
        switch klick {
        case .ingenting: break
        case let .fil(url): innehall.userInfo = ["fil": url.path]
        case let .mappIFinder(url): innehall.userInfo = ["mapp": url.path]
        }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: innehall, trigger: nil)) { fel in
            if let fel { Logg.skriv("Notisen kunde inte skickas: \(fel)") }
        }
    }

    /// Appen ligger i menyraden och räknas alltid som aktiv; notisen ska ändå synas.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if let fil = info["fil"] as? String {
            Logg.skriv("Notisen klickad: öppnar \(fil)")
            NSWorkspace.shared.open(URL(fileURLWithPath: fil))
        } else if let mapp = info["mapp"] as? String {
            Logg.skriv("Notisen klickad: visar \(mapp) i Finder")
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: mapp)])
        }
        completionHandler()
    }
}
