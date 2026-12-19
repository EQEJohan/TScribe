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

    // whisper (6.7). Värdena speglar inställningarna i 9.3 och läses om efter varje steg.
    enum WhisperSteg: String { case uppdaterar, kontrollerar }
    @Published private(set) var whisperInstallerad: String?
    @Published private(set) var whisperTillganglig: String?
    @Published private(set) var whisperLast = false
    @Published private(set) var whisperUtfall: String?
    @Published private(set) var whisperKontrolleradSenast: Date?
    @Published private(set) var whisperSteg: WhisperSteg?
    /// Versionen som uppdateras till eller kontrolleras, för menyraderna.
    @Published private(set) var whisperMal: String?
    @Published private(set) var brewFinns = true
    private var whisperMisslyckadSenast: Date?
    private var whisperKontrollerarBrew = false
    /// Sätter kön på paus (sant) eller släpper den (falskt).
    var pausaKon: (Bool) -> Void = { _ in }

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
        lasWhisper()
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
                self?.omDetArDags()
                Task { await self?.vidStartWhisper() }
            }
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

    var nagotPagar: Bool { arbetar() || appUppdateras || whisperSteg != nil }

    private func omDetArDags() {
        // Var och en för sig: att appen nyss kontrollerades säger inget om whisper.
        if Underhallsregler.skaKontrollera(nu: Date(), senastLyckad: appKontrolleradSenast,
                                           senastMisslyckad: appMisslyckadSenast, arbetar: arbetar(),
                                           paslaget: kontrollPaslagen) {
            Task { await kontrolleraApp() }
        }
        if Underhallsregler.skaKontrollera(nu: Date(), senastLyckad: whisperKontrolleradSenast,
                                           senastMisslyckad: whisperMisslyckadSenast, arbetar: arbetar(),
                                           paslaget: kontrollPaslagen) {
            Task { await kontrolleraWhisper() }
        }
    }

    /// Kontrollen av båda, från knappen `Sök efter uppdateringar nu`.
    func kontrolleraAlla() async {
        await kontrolleraApp()
        await kontrolleraWhisper()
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

    // MARK: whisper (6.7)

    private func lasWhisper() {
        whisperInstallerad = Installningar.strang("whisperInstallerad")
        whisperLast = Installningar.strang("whisperLast") == "1"
        whisperTillganglig = whisperLast ? nil : Installningar.strang("whisperTillganglig")
        whisperUtfall = Installningar.strang("whisperKontrollUtfall")
        whisperKontrolleradSenast = Installningar.datum("whisperKontrolleradSenast")
    }

    private func gang() -> WhisperUppdatering {
        WhisperUppdatering(brew: Installningar.brew, lager: Installningar.lager, loggmapp: Logg.mapp) { cli, medCarry in
            await Underhall.riktigKorning(cli, medCarry: medCarry)
        }
    }

    /// Del 2 av kontrollen: en kort fil från `say`, omvandlad, genom samma anrop som de riktiga jobben.
    nonisolated static func riktigKorning(_ cli: URL, medCarry: Bool) async -> Bool {
        let modell = Modell.forSprak(Installningar.sprak)
        guard modell.finns() else {
            Logg.skriv("Kontrollen av whisper: ingen modell är hämtad, så bara hjälptexten kontrollerades"); return true
        }
        let fm = FileManager.default
        let t = fm.temporaryDirectory.appendingPathComponent("tscribe-kontroll-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: t, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: t) }
        let aiff = t.appendingPathComponent("prov.aiff"), wav = t.appendingPathComponent("prov.wav")
        let borjan = Date()
        let s = await Korning.kor("/usr/bin/say", ["-o", aiff.path, "Detta är ett prov av transkriberingen."], tidsgrans: 60)
        guard s.status == 0 else { Logg.skriv("Kontrollen av whisper: say misslyckades: \(s.fel)"); return false }
        do { _ = try await Omvandlare.omvandla(aiff, till: wav) } catch {
            Logg.skriv("Kontrollen av whisper: omvandlingen misslyckades: \(error)"); return false
        }
        var a = WhisperAnrop(program: cli, modell: modell.fil(), ljud: wav, sprak: modell.sprak,
                             utfil: t.appendingPathComponent("transkript"), prompt: "Namn och termer: prov.")
        a.bararPrompt = medCarry
        let k = await Korning.kor(cli.path, a.argument, tidsgrans: 300)
        let ok = WhisperKontroll.korningGodkand(avslutskod: k.status, stderr: k.fel, txt: a.textfil, srt: a.srtfil)
        Logg.skriv(String(format: "Kontrollen av whisper: körningen med %@ %@ på %.1f s", cli.path, ok ? "godkänd" : "underkänd",
                          Date().timeIntervalSince(borjan)))
        return ok
    }

    /// Frågar Homebrew om en nyare whisper finns. Fel syns bara i loggen och på statusraden (6.7).
    func kontrolleraWhisper() async {
        guard whisperSteg == nil, !whisperKontrollerarBrew else { return }
        let g = gang()
        guard FileManager.default.isExecutableFile(atPath: g.brew) else {
            brewFinns = false
            Logg.skriv("Homebrew hittades inte (\(g.brew)); whisper kontrolleras inte")
            vidAndring(); return
        }
        brewFinns = true
        whisperKontrollerarBrew = true
        switch await g.kontrollera() {
        case let .klar(o):
            Logg.skriv("whisper: installerad \(o.installerad ?? "?"), \(o.tillganglig.map { "version \($0) finns" } ?? "ingen nyare")\(o.last ? ", låst med brew pin" : "")")
        case let .misslyckad(text):
            whisperMisslyckadSenast = Date()
            Logg.skriv("Kontrollen av whisper misslyckades: \(text)")
        }
        whisperKontrollerarBrew = false
        lasWhisper(); vidAndring()
        await kontrolleraInstalleradOmBehovs()
    }

    /// Vid start: läser den installerade versionen och kontrollerar den om den inte är kontrollerad (6.7).
    private func vidStartWhisper() async {
        let g = gang()
        guard FileManager.default.isExecutableFile(atPath: g.brew) else { brewFinns = false; vidAndring(); return }
        if let v = await g.installerad() { Installningar.satt(v, for: "whisperInstallerad") }
        lasWhisper(); vidAndring()
        await kontrolleraInstalleradOmBehovs()
    }

    /// Kontrollen av det som är installerat, när versionen skiljer sig från den senast godkända eller när
    /// en uppdatering avbröts. Spelas något in eller arbetar kön görs den en minut senare.
    private func kontrolleraInstalleradOmBehovs() async {
        guard whisperSteg == nil else { return }
        let behovs = Installningar.strang("whisperKontrollBehovs") == "1"
        let installerad = Installningar.strang("whisperInstallerad")
        guard behovs || (installerad != nil && installerad != Installningar.strang("whisperVerifieradVersion")) else { return }
        if arbetar() || appUppdateras {
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
                Task { await self?.kontrolleraInstalleradOmBehovs() }
            }
            return
        }
        Logg.skriv("whisper \(installerad ?? "?") kontrolleras (godkänd senast: \(Installningar.strang("whisperVerifieradVersion") ?? "ingen")\(behovs ? ", en uppdatering avbröts" : ""))")
        let fore = whisperUtfall
        borja(.kontrollerar, mal: installerad)
        let utfall = await gang().kontrolleraInstallerad(version: installerad)
        sluta()
        Logg.skriv("Kontrollen av whisper \(installerad ?? "?"): \(utfall.rawValue)")
        if utfall == .underkand && fore != "underkand" { visaWhisperFungerarInte(logg: nil) }
    }

    private func borja(_ steg: WhisperSteg, mal: String?) {
        whisperSteg = steg; whisperMal = mal
        pausaKon(true); vidAndring()
    }

    private func sluta() {
        whisperSteg = nil; whisperMal = nil
        lasWhisper(); pausaKon(false); vidAndring()
    }

    /// Menyraden `Uppdatera whisper` (6.7). Startar direkt, utan fråga.
    func uppdateraWhisper() {
        guard !nagotPagar else {
            Logg.skriv("Uppdatering av whisper vald när något pågår; görs inte")
            vidFel("upptagen"); return
        }
        let mal = whisperTillganglig
        let fore = whisperUtfall
        Logg.skriv("Uppdatering av whisper startad: \(whisperInstallerad ?? "?") → \(mal ?? "?")")
        borja(.uppdaterar, mal: mal)
        Task {
            let r = await gang().uppdatera(vidKontroll: { @MainActor [weak self] in
                self?.whisperSteg = .kontrollerar
                self?.vidAndring()
            })
            sluta()
            Logg.skriv("Uppdateringen av whisper: \(r.fran ?? "?") → \(r.till ?? "?"), kontrollen \(r.utfall.rawValue)\(r.uppgraderingMisslyckades ? ", brew upgrade blev inte av" : ""); logg \(r.logg.path)")
            if r.uppgraderingMisslyckades {
                notiser.whisperKundeInteUppdateras(version: r.fran ?? r.till ?? "?", logg: r.logg)
                vidFel("whisperUppdateringMisslyckades")
                if r.utfall == .underkand && fore != "underkand" { visaWhisperFungerarInte(logg: r.logg) }
                return
            }
            switch r.utfall {
            case .godkand: notiser.whisperUppdaterat(version: r.till ?? "?", utanBararPrompt: false)
            case .godkandUtanCarry: notiser.whisperUppdaterat(version: r.till ?? "?", utanBararPrompt: true)
            case .reserv: notiser.whisperFungerarInte(ny: r.till ?? "?", gammal: r.fran ?? "?", logg: r.logg)
            case .underkand: visaWhisperFungerarInte(logg: r.logg)
            }
        }
    }

    /// `Kontrollera igen` på statusrad 5.
    func kontrolleraWhisperIgen() {
        guard !nagotPagar else { vidFel("upptagen"); return }
        Installningar.satt("1", for: "whisperKontrollBehovs")
        Task { await kontrolleraInstalleradOmBehovs() }
    }

    /// Varningsrutan i avsnitt 11 när ingen whisper klarar kontrollen. Visas inte i provläge.
    private func visaWhisperFungerarInte(logg: URL?) {
        Logg.skriv("whisper fungerar inte efter uppdateringen")
        guard !provlage else { return }
        DispatchQueue.main.async {
            let ruta = NSAlert()
            ruta.alertStyle = .warning
            ruta.messageText = "whisper fungerar inte efter uppdateringen."
            ruta.informativeText = "Du kan spela in som vanligt och ljudet sparas, men det går inte att transkribera förrän whisper fungerar igen. Öppna Terminal och kör: brew reinstall whisper-cpp. Hjälper inte det: vänta på nästa version, som TScribe erbjuder i menyn."
            ruta.addButton(withTitle: "Kopiera kommandot")
            ruta.addButton(withTitle: "Öppna loggen")
            ruta.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            switch ruta.runModal() {
            case .alertFirstButtonReturn:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("brew reinstall whisper-cpp", forType: .string)
            case .alertSecondButtonReturn:
                NSWorkspace.shared.open(logg ?? Logg.mapp.appendingPathComponent("tscribe.log"))
            default: break
            }
        }
    }

    /// Statusrad 5 (9.4).
    func whisperStatusrad() -> String {
        Underhallsregler.whisperStatus(brewFinns: brewFinns, installerad: whisperInstallerad, tillganglig: whisperTillganglig,
                                       last: whisperLast, utfall: whisperUtfall, reserv: Installningar.strang("whisperReserv"),
                                       kontrollerad: whisperKontrolleradSenast)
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
