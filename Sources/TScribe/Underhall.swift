import AppKit
import Foundation
import TScribeKarna

/// Underhållet (6.7, 10.8, 10.9): kontrollen av om en nyare version av appen finns och uppdateringen
/// från menyn. Kontrollerna görs 15 sekunder efter start och sedan när en timer per timme säger att
/// det är dags (Underhallsregler); i provläge bara på kommandot `kontrollera`, eller med `--kontroller`.
@MainActor
final class Underhall: ObservableObject {
    /// Den nyare version som kodförrådet har, eller nil.
    @Published private(set) var appTillganglig: (commit: String, datum: Date)?
    /// Sant medan `installera.sh --fran-appen` körs.
    @Published private(set) var appUppdateras = false
    @Published private(set) var appKontrollFel: String?
    @Published private(set) var appKontrolleradSenast: Date?
    @Published private(set) var appMisslyckadSenast: Date?
    /// Sant medan en kontroll körs, så att knappen i inställningsfönstret är grå.
    @Published private(set) var kontrollerar = false

    let version = Appversion.installerad
    private let provlage: Bool
    private let notiser: Notiser
    private let upptagenfil: URL
    /// Spelar appen in, eller är kön inte tom?
    private let arbetar: () -> Bool
    /// Anropas efter varje ändring, så att tillståndsfilen skrivs.
    var vidAndring: () -> Void = {}
    /// Felkod till tillståndsfilen i provläge (14.3).
    var vidFel: (String) -> Void = { _ in }
    private var timer: Timer?

    init(provlage: Bool, kontroller: Bool, notiser: Notiser, upptagenfil: URL, arbetar: @escaping () -> Bool) {
        self.provlage = provlage
        self.notiser = notiser
        self.upptagenfil = upptagenfil
        self.arbetar = arbetar
        if let c = Installningar.strang("appTillgangligCommit"), let d = Installningar.datum("appTillgangligDatum") {
            appTillganglig = (c, d)
        }
        appKontrollFel = Installningar.strang("appKontrollFel")
        appKontrolleradSenast = Installningar.datum("appKontrolleradSenast")
        appMisslyckadSenast = Installningar.datum("appKontrollMisslyckadSenast")
        // Notisen när appen har startat i en ny version (10.9 punkt 7). Första gången på en dator ingen notis.
        if let commit = version.commit {
            let forra = Installningar.strang("senastKordCommit")
            if let forra, forra != commit, let datum = version.datum {
                notiser.appenUppdaterad(datum: Datumtext.medAr(datum), commit: String(commit.prefix(7)))
            }
            Installningar.satt(commit, for: "senastKordCommit")
            // Har appen redan den version som stod som tillgänglig är raden inaktuell.
            if appTillganglig?.commit == commit { sattTillganglig(nil) }
        }
        if !provlage || kontroller {
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.omDetArDags() }
            timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.omDetArDags() }
            }
        }
    }

    var kontrollPaslagen: Bool { Installningar.strang("kontrolleraUppdateringar").map { $0 != "false" && $0 != "0" } ?? true }

    /// Kodmappen: inställningen `kodmapp` går före stämpeln i Info.plist (9.3, 10.7).
    var kodmapp: URL? {
        (Installningar.strang("kodmapp") ?? version.kodmapp).map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    var nagotPagar: Bool { arbetar() || appUppdateras }

    private func omDetArDags() {
        guard Underhallsregler.skaKontrollera(nu: Date(), senastLyckad: appKontrolleradSenast,
                                              senastMisslyckad: appMisslyckadSenast, arbetar: arbetar(),
                                              paslaget: kontrollPaslagen) else { return }
        Task { await kontrolleraApp() }
    }

    // MARK: Appens version (10.8)

    /// Gör kontrollen nu. Fel syns bara i inställningsfönstret.
    func kontrolleraApp() async {
        guard !kontrollerar else { return }
        if version.egnaAndringar {
            Logg.skriv("Appens version kontrolleras inte: byggd från en kodmapp med egna ändringar"); return
        }
        guard let commit = version.commit else { Logg.skriv("Appens version kontrolleras inte: appen saknar stämplar"); return }
        guard let kodmapp else { sattFel("kodmappSaknas"); return }
        kontrollerar = true
        defer { kontrollerar = false; vidAndring() }
        let svar = await Appkontroll.kontrollera(kodmapp: kodmapp, commit: commit)
        switch svar {
        case .ingenNy:
            Logg.skriv("Appens version: ingen nyare finns")
            sattTillganglig(nil); lyckad()
        case let .ny(c, d):
            Logg.skriv("Appens version: \(c.prefix(7)) från \(Datumtext.kort(d)) finns")
            sattTillganglig((c, d)); lyckad()
        case let .fel(kod):
            Logg.skriv("Kontrollen av appens version misslyckades: \(kod)")
            sattFel(kod)
        }
    }

    private func lyckad() {
        appKontrolleradSenast = Date()
        appKontrollFel = nil
        Installningar.satt(Installningar.iso(appKontrolleradSenast!), for: "appKontrolleradSenast")
        Installningar.satt(nil, for: "appKontrollFel")
    }

    private func sattFel(_ kod: String) {
        appKontrollFel = kod
        appMisslyckadSenast = Date()
        Installningar.satt(kod, for: "appKontrollFel")
        Installningar.satt(Installningar.iso(appMisslyckadSenast!), for: "appKontrollMisslyckadSenast")
        vidAndring()
    }

    private func sattTillganglig(_ t: (commit: String, datum: Date)?) {
        appTillganglig = t
        Installningar.satt(t?.commit, for: "appTillgangligCommit")
        Installningar.satt(t.map { Installningar.iso($0.datum) }, for: "appTillgangligDatum")
    }

    // MARK: Uppdateringen (10.9)

    /// Startar `installera.sh --fran-appen` som en egen process, med utdata till en fil, så att den
    /// lever vidare när den avslutar appen. Får appen avslutskoden blev bytet inte av.
    func uppdateraApp() {
        guard !nagotPagar else {
            Logg.skriv("Uppdatering av appen vald när något pågår; görs inte")
            vidFel("upptagen"); return
        }
        guard let kodmapp else { sattFel("kodmappSaknas"); return }
        let skript = kodmapp.appendingPathComponent("skript/installera.sh")
        let logg = Logg.mapp.appendingPathComponent("uppdatering.log")
        FileManager.default.createFile(atPath: logg.path, contents: Data())
        guard let ut = try? FileHandle(forWritingTo: logg) else { Logg.skriv("uppdatering.log gick inte att öppna"); return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [skript.path, "--fran-appen"]
        p.currentDirectoryURL = kodmapp
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["TSCRIBE_UPPTAGEN"] = upptagenfil.path
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = ut
        p.standardError = ut
        p.terminationHandler = { [weak self] proc in
            let kod = proc.terminationStatus
            Task { @MainActor in self?.uppdateringSlut(kod: kod, logg: logg) }
        }
        do { try p.run() } catch {
            Logg.skriv("installera.sh kunde inte startas: \(error)"); return
        }
        Logg.skriv("Uppdatering av appen startad: \(skript.path) --fran-appen, process \(p.processIdentifier)")
        appUppdateras = true
        vidAndring()
    }

    private func uppdateringSlut(kod: Int32, logg: URL) {
        appUppdateras = false
        Logg.skriv("installera.sh --fran-appen avslutades med kod \(kod); bytet blev inte av")
        let utfall = Underhallsregler.appUtfall(avslutskod: kod)
        if kod == 3 {
            notiser.uppdateringenVantar()
            vidFel("uppdateringUppskjuten")
        } else {
            notiser.appenKundeInteUppdateras(orsak: utfall.text, logg: logg)
            vidFel("appUppdateringMisslyckades")
        }
        vidAndring()
    }

    // MARK: Texter

    /// Statusrad 6 (9.4).
    func statusrad() -> String {
        let bas = "TScribe – \(version.text())."
        if version.egnaAndringar { return bas + " Byggd från en kodmapp med egna ändringar – uppdateras för hand." }
        var s = bas
        switch appKontrollFel {
        case "inloggning": s += " Kunde inte kontrollera: den här datorn är inte inloggad på GitHub. Kör installationskommandot i Terminal igen."
        case "kodmappSaknas": s += " Kunde inte kontrollera: kodmappen saknas. Kör installationskommandot i Terminal igen."
        default:
            if let t = appTillganglig { s += " Version från \(Datumtext.dag(t.datum)) finns." }
            else if let k = appKontrolleradSenast { s += " Kontrollerad \(Datumtext.kort(k))." }
            else { s += " Inte kontrollerad ännu." }
        }
        if let m = appMisslyckadSenast, appKontrolleradSenast.map({ m > $0 }) ?? true {
            s += " Senaste försöket misslyckades \(Datumtext.kort(m))."
        }
        return s
    }
}
