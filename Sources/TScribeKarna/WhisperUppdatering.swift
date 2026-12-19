import Foundation

/// Var inställningarna i 9.3 läses och skrivs; appen ger sina (UserDefaults eller provlägets fil),
/// testerna en ordbok.
public protocol Installningslager: AnyObject, Sendable {
    func strang(_ nyckel: String) -> String?
    func satt(_ varde: String?, for nyckel: String)
}

public final class Ordbokslager: Installningslager, @unchecked Sendable {
    private var d: [String: String]
    private let las = NSLock()
    public init(_ d: [String: String] = [:]) { self.d = d }
    public func strang(_ nyckel: String) -> String? { las.withLock { d[nyckel] } }
    public func satt(_ varde: String?, for nyckel: String) { las.withLock { d[nyckel] = varde } }
}

/// Gången i 6.7: kontrollen mot Homebrew, uppgraderingen och kontrollen efteråt. Del 2 av kontrollen,
/// den riktiga körningen, ges av den som anropar: appen kör `whisper-cli` med modellen, testerna en egen.
public struct WhisperUppdatering: Sendable {
    public let brew: String
    public let lager: Installningslager
    public let loggmapp: URL
    /// Del 2 för en viss `whisper-cli`: sant när körningen godkänns. Det andra argumentet säger om
    /// `--carry-initial-prompt` ska med, vilket det inte ska när hjälptexten saknar flaggan.
    public let korning: @Sendable (URL, Bool) async -> Bool
    public var tidsgransKontroll: TimeInterval = 120
    public var tidsgransUppgradering: TimeInterval = 20 * 60

    public init(brew: String, lager: Installningslager, loggmapp: URL, korning: @escaping @Sendable (URL, Bool) async -> Bool) {
        self.brew = brew; self.lager = lager; self.loggmapp = loggmapp; self.korning = korning
    }

    // MARK: Kontrollen mot Homebrew

    public enum Kontrollsvar: Sendable, Equatable {
        case klar(Brew.Outdated)
        case misslyckad(String)
    }

    /// Frågar Homebrew. Lyckas det sparas svaret (9.3); annars ändras ingenting utom en loggrad hos anroparen.
    public func kontrollera() async -> Kontrollsvar {
        guard FileManager.default.isExecutableFile(atPath: brew) else { return .misslyckad("brew saknas: \(brew)") }
        let o = await Korning.kor(brew, ["outdated", "--json=v2", "--formula", Brew.formel], tidsgrans: tidsgransKontroll)
        guard o.status == 0 else { return .misslyckad("brew outdated gav avslutskod \(o.status): \(o.fel.prefix(300))") }
        var svar: Brew.Outdated
        do { svar = try Brew.tolkaOutdated(json: o.ut, stderr: o.fel) }
        catch { return .misslyckad("brew outdated gick inte att tolka (\(error)): \(o.fel.prefix(300))") }
        let l = await Korning.kor(brew, ["list", "--versions", Brew.formel], tidsgrans: tidsgransKontroll)
        guard let installerad = Brew.tolkaVersioner(l.ut) else { return .misslyckad("brew list gav ingen version: \(l.ut)") }
        svar.installerad = installerad
        lager.satt(installerad, for: "whisperInstallerad")
        lager.satt(svar.last ? nil : svar.tillganglig, for: "whisperTillganglig")
        lager.satt(svar.last ? "1" : nil, for: "whisperLast")
        lager.satt(ISO8601DateFormatter().string(from: Date()), for: "whisperKontrolleradSenast")
        return .klar(svar)
    }

    public func installerad() async -> String? {
        Brew.tolkaVersioner(await Korning.kor(brew, ["list", "--versions", Brew.formel], tidsgrans: tidsgransKontroll).ut)
    }

    // MARK: Kontrollen av en whisper-cli (6.7)

    public func kontrollera(cli: URL) async -> (hjalp: WhisperKontroll.Hjalp, korning: Bool) {
        guard FileManager.default.isExecutableFile(atPath: cli.path) else { return (.underkand(saknas: []), false) }
        let h = await Korning.kor(cli.path, ["--help"], tidsgrans: 60)
        let hjalp = WhisperKontroll.tolkaHjalp(h.fel + h.ut, avslutskod: h.status)
        if case .underkand = hjalp { return (hjalp, false) }
        return (hjalp, await korning(cli, hjalp == .godkand))
    }

    // MARK: Uppdateringen

    public struct Resultat: Sendable, Equatable {
        /// Utfallet av kontrollen efteråt.
        public var utfall: WhisperKontroll.Utfall
        /// Sant när `brew upgrade` misslyckades eller inte bytte version (avsnitt 11).
        public var uppgraderingMisslyckades: Bool
        public var fran: String?
        public var till: String?
        public var logg: URL
    }

    /// Hela gången: `whisperKontrollBehovs` är sant under tiden och falskt efteråt.
    public func uppdatera(nu: Date = Date(), vidKontroll: @Sendable () async -> Void = {}) async -> Resultat {
        let fore = await installerad()
        lager.satt("1", for: "whisperKontrollBehovs")
        let f = DateFormatter()
        f.locale = Locale(identifier: "sv_SE"); f.dateFormat = "yyyy-MM-dd_HH.mm.ss"
        let logg = loggmapp.appendingPathComponent("whisper-uppdatering-\(f.string(from: nu)).log")
        let u = await Korning.kor(brew, ["upgrade", "--formula", Brew.formel], miljo: ["HOMEBREW_NO_INSTALL_CLEANUP": "1"],
                                  tidsgrans: tidsgransUppgradering)
        try? FileManager.default.createDirectory(at: loggmapp, withIntermediateDirectories: true)
        try? ("$ brew upgrade --formula \(Brew.formel)\n" + u.ut + u.fel + "\navslutskod \(u.status)\n")
            .write(to: logg, atomically: true, encoding: .utf8)
        let efter = await installerad()
        await vidKontroll()

        if u.status != 0 || efter == nil || efter == fore {
            // Uppdateringen blev inte av: kontrollen körs på det som nu är installerat (avsnitt 11).
            let utfall = await kontrolleraInstallerad(version: efter)
            return Resultat(utfall: utfall, uppgraderingMisslyckades: true, fran: fore, till: efter, logg: logg)
        }
        let (hjalp, korning) = await kontrollera(cli: Brew.whisperCli(brew: brew))
        var gammal: Bool? = nil
        let gammalCli = fore.map { Brew.cellarCli(brew: brew, version: $0) }
        if WhisperKontroll.utfall(hjalp: hjalp, korning: korning, gammalGodkand: nil) == .underkand,
           let gammalCli, FileManager.default.fileExists(atPath: gammalCli.path) {
            let g = await kontrollera(cli: gammalCli)
            gammal = WhisperKontroll.utfall(hjalp: g.hjalp, korning: g.korning, gammalGodkand: nil) != .underkand
        }
        var utfall = WhisperKontroll.utfall(hjalp: hjalp, korning: korning, gammalGodkand: gammal)
        // En reservversion från en tidigare uppdatering som fortfarande fungerar används vidare.
        var reservKvar = false
        if utfall == .underkand, let r = lager.strang("whisperReserv"), r != gammalCli?.path {
            let g = await kontrollera(cli: URL(fileURLWithPath: r))
            reservKvar = WhisperKontroll.utfall(hjalp: g.hjalp, korning: g.korning, gammalGodkand: nil) != .underkand
            if reservKvar { utfall = .reserv }
        }
        switch utfall {
        case .godkand, .godkandUtanCarry:
            _ = await Korning.kor(brew, ["cleanup", Brew.formel], tidsgrans: tidsgransKontroll)
            lager.satt(nil, for: "whisperReserv")
            lager.satt(efter, for: "whisperVerifieradVersion")
        case .reserv:
            if !reservKvar { lager.satt(gammalCli?.path, for: "whisperReserv") }
        case .underkand:
            // Ingen fungerar: en reserv som inte heller klarar kontrollen ska inte väljas före den installerade.
            lager.satt(nil, for: "whisperReserv")
        }
        lager.satt(utfall.rawValue, for: "whisperKontrollUtfall")
        lager.satt(efter, for: "whisperInstallerad")
        lager.satt(nil, for: "whisperTillganglig")
        lager.satt(nil, for: "whisperKontrollBehovs")
        return Resultat(utfall: utfall, uppgraderingMisslyckades: false, fran: fore, till: efter, logg: logg)
    }

    /// Kontrollen av det som är installerat, utan uppgradering: vid start när versionen skiljer sig
    /// från `whisperVerifieradVersion` eller `whisperKontrollBehovs` är sant, och efter en misslyckad
    /// uppgradering. En reservversion som redan är satt prövas om den installerade faller.
    public func kontrolleraInstallerad(version: String?) async -> WhisperKontroll.Utfall {
        let (hjalp, korning) = await kontrollera(cli: Brew.whisperCli(brew: brew))
        var utfall = WhisperKontroll.utfall(hjalp: hjalp, korning: korning, gammalGodkand: nil)
        if utfall == .underkand, let reserv = lager.strang("whisperReserv") {
            let g = await kontrollera(cli: URL(fileURLWithPath: reserv))
            if WhisperKontroll.utfall(hjalp: g.hjalp, korning: g.korning, gammalGodkand: nil) != .underkand { utfall = .reserv }
        }
        if utfall == .godkand || utfall == .godkandUtanCarry {
            lager.satt(nil, for: "whisperReserv")
            lager.satt(version, for: "whisperVerifieradVersion")
        }
        lager.satt(utfall.rawValue, for: "whisperKontrollUtfall")
        lager.satt(nil, for: "whisperKontrollBehovs")
        return utfall
    }
}
