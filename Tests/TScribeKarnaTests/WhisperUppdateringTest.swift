import Foundation
import Testing
@testable import TScribeKarna

/// De låtsade programmen i Tests/Hjalpskript/.
enum Hjalpskript {
    static let mapp = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Hjalpskript", isDirectory: true)

    /// Ett låtsat Homebrew-prefix med `installerad` som installerad version. Ger sökvägen till brew.
    static func nyBrew(i mapp: URL, installerad: String, typ: String = "hel") throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [self.mapp.appendingPathComponent("ny-brew.sh").path, mapp.path, installerad, typ]
        let ut = Pipe(); p.standardOutput = ut
        try p.run(); p.waitUntilExit()
        return String(decoding: ut.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func satt(_ mapp: URL, _ fil: String, _ varde: String) throws {
        try varde.write(to: mapp.appendingPathComponent("prov/\(fil)"), atomically: true, encoding: .utf8)
    }

    static func anrop(_ mapp: URL) -> String {
        (try? String(contentsOf: mapp.appendingPathComponent("prov/anrop.log"), encoding: .utf8)) ?? ""
    }
}

/// Gången i 6.7 mot ett låtsat brew och låtsade whisper-cli. Del 2 (den riktiga körningen) är här en
/// körning av den låtsade whisper-cli med appens argument, utan modell.
@Suite struct WhisperUppdateringTest {
    static func uppdatering(_ brew: String, _ lager: Ordbokslager, _ logg: URL) -> WhisperUppdatering {
        WhisperUppdatering(brew: brew, lager: lager, loggmapp: logg) { cli, medCarry in
            let ut = FileManager.default.temporaryDirectory.appendingPathComponent("wk-\(UUID().uuidString)")
            var a = WhisperAnrop(program: cli, modell: URL(fileURLWithPath: "/m"), ljud: URL(fileURLWithPath: "/l"),
                                 sprak: "sv", utfil: ut, prompt: "Namn och termer: prov.")
            a.bararPrompt = medCarry
            let k = await Korning.kor(cli.path, a.argument, tidsgrans: 30)
            defer { try? FileManager.default.removeItem(at: a.textfil); try? FileManager.default.removeItem(at: a.srtfil) }
            return WhisperKontroll.korningGodkand(avslutskod: k.status, stderr: k.fel, txt: a.textfil, srt: a.srtfil)
        }
    }

    @Test func kontrollenSparasSvaret() async throws {
        let t = try TillfalligMapp()
        let brew = try Hjalpskript.nyBrew(i: t.url, installerad: "1.8.2")
        let lager = Ordbokslager()
        try Hjalpskript.satt(t.url, "nasta", "1.8.3")
        let u = Self.uppdatering(brew, lager, t.url.appendingPathComponent("loggar"))
        #expect(await u.kontrollera() == .klar(Brew.Outdated(tillganglig: "1.8.3", installerad: "1.8.2", last: false)))
        #expect(lager.strang("whisperTillganglig") == "1.8.3")
        #expect(lager.strang("whisperInstallerad") == "1.8.2")
        // Utan nätverk ändras ingenting.
        try Hjalpskript.satt(t.url, "outdated-kod", "0")
        if case .klar = await u.kontrollera() { Issue.record("ett nätverksfel räknades som svar") }
        #expect(lager.strang("whisperTillganglig") == "1.8.3")
    }

    @Test func lyckadUppgraderingStadarOchTommerReserv() async throws {
        let t = try TillfalligMapp()
        let brew = try Hjalpskript.nyBrew(i: t.url, installerad: "1.8.2")
        try Hjalpskript.satt(t.url, "nasta", "1.8.3")
        let lager = Ordbokslager(["whisperReserv": "/gammal/whisper-cli"])
        let r = await Self.uppdatering(brew, lager, t.url.appendingPathComponent("loggar")).uppdatera()
        #expect(r.utfall == .godkand)
        #expect(!r.uppgraderingMisslyckades)
        #expect(lager.strang("whisperReserv") == nil)
        #expect(lager.strang("whisperVerifieradVersion") == "1.8.3")
        #expect(lager.strang("whisperKontrollBehovs") == nil)
        #expect(Hjalpskript.anrop(t.url).contains("cleanup whisper.cpp"))
        #expect(!FileManager.default.fileExists(atPath: t.url.appendingPathComponent("Cellar/whisper.cpp/1.8.2").path))
        #expect(FileManager.default.fileExists(atPath: r.logg.path))
    }

    @Test func misslyckadUppgraderingLamnarAlltSomDetVar() async throws {
        let t = try TillfalligMapp()
        let brew = try Hjalpskript.nyBrew(i: t.url, installerad: "1.8.2")
        try Hjalpskript.satt(t.url, "nasta", "1.8.3")
        try Hjalpskript.satt(t.url, "upgrade-kod", "1")
        let lager = Ordbokslager()
        let r = await Self.uppdatering(brew, lager, t.url.appendingPathComponent("loggar")).uppdatera()
        #expect(r.uppgraderingMisslyckades)
        #expect(r.utfall == .godkand)
        #expect(lager.strang("whisperReserv") == nil)
        #expect(!Hjalpskript.anrop(t.url).contains("cleanup"))
        #expect(FileManager.default.fileExists(atPath: t.url.appendingPathComponent("Cellar/whisper.cpp/1.8.2").path))
    }

    @Test func sammaVersionEfteratRaknasSomFel() async throws {
        let t = try TillfalligMapp()
        let brew = try Hjalpskript.nyBrew(i: t.url, installerad: "1.8.2")
        let r = await Self.uppdatering(brew, Ordbokslager(), t.url.appendingPathComponent("loggar")).uppdatera()
        #expect(r.uppgraderingMisslyckades)
        #expect(r.fran == "1.8.2" && r.till == "1.8.2")
    }

    @Test func nyUtanSrtMedGamlaKvarGerReserv() async throws {
        let t = try TillfalligMapp()
        let brew = try Hjalpskript.nyBrew(i: t.url, installerad: "1.8.2")
        try Hjalpskript.satt(t.url, "nasta", "1.8.3")
        try Hjalpskript.satt(t.url, "nasta-typ", "utan-srt")
        let lager = Ordbokslager()
        let r = await Self.uppdatering(brew, lager, t.url.appendingPathComponent("loggar")).uppdatera()
        #expect(r.utfall == .reserv)
        #expect(lager.strang("whisperReserv") == t.url.appendingPathComponent("Cellar/whisper.cpp/1.8.2/bin/whisper-cli").path)
        #expect(!Hjalpskript.anrop(t.url).contains("cleanup"))
        #expect(lager.strang("whisperKontrollBehovs") == nil)
    }

    @Test func ingenVersionFungerarGerUnderkant() async throws {
        let t = try TillfalligMapp()
        let brew = try Hjalpskript.nyBrew(i: t.url, installerad: "1.8.2")
        try Hjalpskript.satt(t.url, "nasta", "1.8.3")
        try Hjalpskript.satt(t.url, "nasta-typ", "utan-srt")
        try Hjalpskript.satt(t.url, "gamla-bort", "1")
        let lager = Ordbokslager()
        let r = await Self.uppdatering(brew, lager, t.url.appendingPathComponent("loggar")).uppdatera()
        #expect(r.utfall == .underkand)
        #expect(lager.strang("whisperReserv") == nil)
        #expect(lager.strang("whisperKontrollUtfall") == "underkand")
    }

    /// En tidigare reserv som fungerar används vidare när varken den nya eller den nyss gamla gör det.
    @Test func tidigareReservAnvandsVidare() async throws {
        let t = try TillfalligMapp()
        let brew = try Hjalpskript.nyBrew(i: t.url, installerad: "1.8.2")
        let reserv = t.url.appendingPathComponent("Cellar/whisper.cpp/1.8.2/bin/whisper-cli").path
        try Hjalpskript.satt(t.url, "nasta", "1.8.3")
        try Hjalpskript.satt(t.url, "nasta-typ", "utan-srt")
        let lager = Ordbokslager()
        _ = await Self.uppdatering(brew, lager, t.url.appendingPathComponent("loggar")).uppdatera()
        #expect(lager.strang("whisperReserv") == reserv)
        try Hjalpskript.satt(t.url, "nasta", "1.8.4")
        try Hjalpskript.satt(t.url, "nasta-typ", "utan-srt")
        try Hjalpskript.satt(t.url, "gamla-bort", "1")
        let r = await Self.uppdatering(brew, lager, t.url.appendingPathComponent("loggar")).uppdatera()
        #expect(r.utfall == .reserv)
        #expect(lager.strang("whisperReserv") == reserv)
    }

    /// `whisperKontrollBehovs` är sant medan uppgraderingen körs.
    @Test func kontrollBehovsUnderGangen() async throws {
        let t = try TillfalligMapp()
        let brew = try Hjalpskript.nyBrew(i: t.url, installerad: "1.8.2")
        try Hjalpskript.satt(t.url, "nasta", "1.8.3")
        try Hjalpskript.satt(t.url, "upgrade-sov", "5")
        let lager = Ordbokslager()
        let u = Self.uppdatering(brew, lager, t.url.appendingPathComponent("loggar"))
        async let r = u.uppdatera()
        // Vänta tills uppgraderingen har börjat (anropet står i loggen), högst 4 sekunder.
        for _ in 0..<40 where !Hjalpskript.anrop(t.url).contains("upgrade") { try await Task.sleep(for: .milliseconds(100)) }
        #expect(lager.strang("whisperKontrollBehovs") == "1")
        #expect(await r.utfall == .godkand)
        #expect(lager.strang("whisperKontrollBehovs") == nil)
    }
}
