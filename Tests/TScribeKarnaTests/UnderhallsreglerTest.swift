import Foundation
import Testing
@testable import TScribeKarna

@Suite struct UnderhallsreglerTest {
    let nu = Date(timeIntervalSince1970: 1_800_000_000)
    let sthlm = TimeZone(identifier: "Europe/Stockholm")!

    @Test func narKontrollenGors() {
        typealias R = Underhallsregler
        #expect(R.skaKontrollera(nu: nu, senastLyckad: nil, senastMisslyckad: nil, arbetar: false, paslaget: true))
        #expect(!R.skaKontrollera(nu: nu, senastLyckad: nu.addingTimeInterval(-23 * 3600), senastMisslyckad: nil, arbetar: false, paslaget: true))
        #expect(R.skaKontrollera(nu: nu, senastLyckad: nu.addingTimeInterval(-24 * 3600), senastMisslyckad: nil, arbetar: false, paslaget: true))
        // En misslyckad efter den senaste lyckade: en timme.
        #expect(!R.skaKontrollera(nu: nu, senastLyckad: nu.addingTimeInterval(-30 * 3600), senastMisslyckad: nu.addingTimeInterval(-59 * 60), arbetar: false, paslaget: true))
        #expect(R.skaKontrollera(nu: nu, senastLyckad: nu.addingTimeInterval(-30 * 3600), senastMisslyckad: nu.addingTimeInterval(-3600), arbetar: false, paslaget: true))
        // En misslyckad före den senaste lyckade räknas inte.
        #expect(!R.skaKontrollera(nu: nu, senastLyckad: nu.addingTimeInterval(-3600), senastMisslyckad: nu.addingTimeInterval(-2 * 3600), arbetar: false, paslaget: true))
        // Aldrig under arbete, aldrig avstängd.
        #expect(!R.skaKontrollera(nu: nu, senastLyckad: nil, senastMisslyckad: nil, arbetar: true, paslaget: true))
        #expect(!R.skaKontrollera(nu: nu, senastLyckad: nil, senastMisslyckad: nil, arbetar: false, paslaget: false))
    }

    @Test func narUppdateringFarStartas() {
        #expect(!Underhallsregler.nagotPagar(spelarIn: false, koTom: true, uppdateringKor: false))
        #expect(Underhallsregler.nagotPagar(spelarIn: true, koTom: true, uppdateringKor: false))
        #expect(Underhallsregler.nagotPagar(spelarIn: false, koTom: false, uppdateringKor: false))
        #expect(Underhallsregler.nagotPagar(spelarIn: false, koTom: true, uppdateringKor: true))
    }

    @Test func menyraderna() throws {
        let d = try #require(ISO8601DateFormatter().date(from: "2026-12-14T10:00:00+01:00"))
        #expect(Underhallsregler.appRad(tillganglig: nil, nagotPagar: false) == nil)
        #expect(Underhallsregler.appRad(tillganglig: d, nagotPagar: false, tidszon: sthlm) == "Uppdatera TScribe (version från 14 dec)")
        #expect(Underhallsregler.appRad(tillganglig: d, nagotPagar: true, tidszon: sthlm) == "Uppdatera TScribe (version från 14 dec) – när inget pågår")
        #expect(Underhallsregler.whisperRad(installerad: "1.8.2", tillganglig: "1.8.3", last: false, nagotPagar: false) == "Uppdatera whisper (1.8.2 → 1.8.3)")
        #expect(Underhallsregler.whisperRad(installerad: "1.8.2", tillganglig: "1.8.3", last: false, nagotPagar: true) == "Uppdatera whisper (1.8.2 → 1.8.3) – när inget pågår")
        #expect(Underhallsregler.whisperRad(installerad: "1.8.2", tillganglig: "1.8.3", last: true, nagotPagar: false) == nil)
        #expect(Underhallsregler.whisperRad(installerad: "1.8.2", tillganglig: nil, last: false, nagotPagar: false) == nil)
    }

    @Test func avslutsfragan() {
        typealias R = Underhallsregler
        #expect(R.avslutsfraga(spelarIn: false, jobb: 0, whisperArbetar: false, appUppdateras: false) == nil)
        #expect(R.avslutsfraga(spelarIn: true, jobb: 0, whisperArbetar: true, appUppdateras: false)
                == "En inspelning pågår. Om du avslutar sparas ljudet, men det transkriberas inte nu.")
        #expect(R.avslutsfraga(spelarIn: false, jobb: 3, whisperArbetar: false, appUppdateras: false)
                == "3 transkriberingar är inte klara. Om du avslutar får du starta dem igen från menyn.")
        #expect(R.avslutsfraga(spelarIn: true, jobb: 2, whisperArbetar: false, appUppdateras: false)
                == "En inspelning pågår och 2 transkriberingar är inte klara. Om du avslutar sparas ljudet, men inget av det transkriberas nu.")
        #expect(R.avslutsfraga(spelarIn: false, jobb: 0, whisperArbetar: true, appUppdateras: true)
                == "whisper uppdateras. Om du avslutar nu görs kontrollen av den nya versionen nästa gång TScribe startar.")
        #expect(R.avslutsfraga(spelarIn: false, jobb: 0, whisperArbetar: false, appUppdateras: true)
                == "TScribe uppdateras och startar snart om av sig själv. Om du avslutar nu fortsätter uppdateringen ändå.")
    }

    @Test func utfallenAvAppensUppdatering() {
        #expect(Underhallsregler.appUtfall(avslutskod: 3).rubrik == "Uppdateringen av TScribe väntar")
        #expect(Underhallsregler.appUtfall(avslutskod: 4).text == "Kodmappen har egna ändringar. Uppdatera för hand i Terminal.")
        #expect(Underhallsregler.appUtfall(avslutskod: 1).text == "Den gamla versionen körs vidare. Klicka för att se loggen.")
        #expect(Underhallsregler.appUtfall(avslutskod: 6).rubrik == "TScribe kunde inte uppdateras")
    }
}

@Suite struct WhisperStatusTest {
    @Test func statusrad5() {
        let s = Underhallsregler.whisperStatus
        #expect(s(false, "1.9.6", nil, false, nil, nil, nil) == "Homebrew hittades inte – whisper kontrolleras inte.")
        #expect(s(true, "1.8.2", "1.8.3", false, "godkand", nil, Date()) == "whisper 1.8.2 – version 1.8.3 finns.")
        #expect(s(true, "1.8.3", nil, false, "reserv", "/opt/homebrew/Cellar/whisper.cpp/1.8.2/bin/whisper-cli", Date())
                == "whisper 1.8.2 används – version 1.8.3 fungerar inte med TScribe.")
        #expect(s(true, "1.8.3", nil, false, "underkand", nil, Date()) == "whisper 1.8.3 fungerar inte. Kör i Terminal: brew reinstall whisper-cpp")
        #expect(s(true, "1.8.2", "1.8.3", true, "godkand", nil, Date()) == "whisper 1.8.2 – låst i Homebrew (brew pin), kontrolleras inte.")
        #expect(s(true, "1.8.2", nil, false, nil, nil, nil) == "whisper 1.8.2 – inte kontrollerad ännu.")
        #expect(s(true, "1.8.2", nil, false, "godkand", nil, Date()).hasPrefix("whisper 1.8.2 – senaste versionen. Kontrollerad "))
    }
}
