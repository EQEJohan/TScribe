import Foundation

/// När underhållet (6.7, 10.8) ska göras och vad menyn ska säga: rena beslut, tillstånd och klockslag
/// in, beslut och text ut (UnderhallsreglerTest).
public enum Underhallsregler {
    /// 24 timmar efter en lyckad kontroll, en timme efter en misslyckad.
    public static let efterLyckad: TimeInterval = 24 * 3600
    public static let efterMisslyckad: TimeInterval = 3600

    /// Ska en kontroll göras nu? Aldrig medan något spelas in eller kön inte är tom, aldrig när
    /// kontrollerna är avstängda; annars när tiden sedan det senaste försöket har gått.
    public static func skaKontrollera(nu: Date, senastLyckad: Date?, senastMisslyckad: Date?,
                                      arbetar: Bool, paslaget: Bool) -> Bool {
        guard paslaget, !arbetar else { return false }
        if let m = senastMisslyckad, senastLyckad.map({ m > $0 }) ?? true {
            return nu.timeIntervalSince(m) >= efterMisslyckad
        }
        if let l = senastLyckad { return nu.timeIntervalSince(l) >= efterLyckad }
        return true
    }

    /// ”Något pågår” (7.2): en inspelning, en kö som inte är tom eller en annan uppdatering.
    public static func nagotPagar(spelarIn: Bool, koTom: Bool, uppdateringKor: Bool) -> Bool {
        spelarIn || !koTom || uppdateringKor
    }

    /// Menyraden för appens uppdatering (7.2), eller nil när ingen nyare version finns.
    public static func appRad(tillganglig: Date?, nagotPagar: Bool, tidszon: TimeZone = .current) -> String? {
        guard let tillganglig else { return nil }
        let rad = "Uppdatera TScribe (version från \(Datumtext.dag(tillganglig, tidszon: tidszon)))"
        return nagotPagar ? rad + " – när inget pågår" : rad
    }

    /// Menyraden för whisper (7.2), eller nil när inget nyare finns eller formeln är låst.
    public static func whisperRad(installerad: String?, tillganglig: String?, last: Bool, nagotPagar: Bool) -> String? {
        guard let tillganglig, let installerad, !last else { return nil }
        let rad = "Uppdatera whisper (\(installerad) → \(tillganglig))"
        return nagotPagar ? rad + " – när inget pågår" : rad
    }

    /// Frågan vid Avsluta (7.4), eller nil när inget pågår. En inspelning eller transkribering väger
    /// tyngre än en uppdatering.
    public static func avslutsfraga(spelarIn: Bool, jobb: Int, whisperArbetar: Bool, appUppdateras: Bool) -> String? {
        switch (spelarIn, jobb) {
        case (true, 0): return "En inspelning pågår. Om du avslutar sparas ljudet, men det transkriberas inte nu."
        case (true, 1): return "En inspelning pågår och en transkribering är inte klar. Om du avslutar sparas ljudet, men inget av det transkriberas nu."
        case (true, let n): return "En inspelning pågår och \(n) transkriberingar är inte klara. Om du avslutar sparas ljudet, men inget av det transkriberas nu."
        case (false, 1): return "En transkribering pågår. Om du avslutar får du starta den igen från menyn."
        case (false, let n) where n > 1: return "\(n) transkriberingar är inte klara. Om du avslutar får du starta dem igen från menyn."
        default: break
        }
        if whisperArbetar { return "whisper uppdateras. Om du avslutar nu görs kontrollen av den nya versionen nästa gång TScribe startar." }
        if appUppdateras { return "TScribe uppdateras och startar snart om av sig själv. Om du avslutar nu fortsätter uppdateringen ändå." }
        return nil
    }

    /// Texten i notisen `TScribe kunde inte uppdateras` och de andra utfallen, efter avslutskoden från
    /// `installera.sh --fran-appen` (avsnitt 11). Rubrik och text.
    public static func appUtfall(avslutskod: Int32) -> (rubrik: String, text: String) {
        switch avslutskod {
        case 3: return ("Uppdateringen av TScribe väntar",
                        "En inspelning eller transkribering pågick när den nya versionen var färdigbyggd. Välj Uppdatera TScribe igen när den är klar.")
        case 4: return ("TScribe kunde inte uppdateras", "Kodmappen har egna ändringar. Uppdatera för hand i Terminal.")
        case 5: return ("TScribe kunde inte uppdateras",
                        "Något som behövs för att bygga appen saknas på den här datorn. Kör installationskommandot i Terminal igen.")
        case 6: return ("TScribe kunde inte uppdateras",
                        "Koden kunde inte hämtas. Kontrollera nätverket. Hjälper inte det: kör installationskommandot i Terminal igen, så loggas datorn in på GitHub på nytt.")
        default: return ("TScribe kunde inte uppdateras", "Den gamla versionen körs vidare. Klicka för att se loggen.")
        }
    }

    /// Statusrad 5 i inställningsfönstret (9.4). `reserv` är sökvägen i `whisperReserv`, vars version
    /// läses ur mappen i Cellar.
    public static func whisperStatus(brewFinns: Bool, installerad: String?, tillganglig: String?, last: Bool,
                                     utfall: String?, reserv: String?, kontrollerad: Date?) -> String {
        guard brewFinns else { return "Homebrew hittades inte – whisper kontrolleras inte." }
        let v = installerad ?? "?"
        if utfall == "underkand" { return "whisper \(v) fungerar inte. Kör i Terminal: brew reinstall whisper-cpp" }
        if utfall == "reserv", let reserv {
            let delar = reserv.split(separator: "/")
            let gammal = delar.count >= 3 ? String(delar[delar.count - 3]) : reserv
            return "whisper \(gammal) används – version \(v) fungerar inte med TScribe."
        }
        if last { return "whisper \(v) – låst i Homebrew (brew pin), kontrolleras inte." }
        if let tillganglig { return "whisper \(v) – version \(tillganglig) finns." }
        guard let kontrollerad else { return "whisper \(v) – inte kontrollerad ännu." }
        return "whisper \(v) – senaste versionen. Kontrollerad \(Datumtext.kort(kontrollerad))."
    }
}
