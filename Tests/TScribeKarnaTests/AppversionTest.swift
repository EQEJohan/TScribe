import Foundation
import Testing
@testable import TScribeKarna

@Suite struct AppversionTest {
    let sthlm = TimeZone(identifier: "Europe/Stockholm")!

    @Test func stamplarnaLases() {
        let v = Appversion(info: ["TScribeKodmapp": "/k", "TScribeCommit": "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678",
                                  "TScribeCommitDatum": "2026-12-12T09:15:00+01:00", "TScribeEgnaAndringar": false])
        #expect(v.kodmapp == "/k")
        #expect(!v.egnaAndringar)
        #expect(v.text(tidszon: sthlm) == "version från 12 dec 2026 (a1b2c3d)")
        #expect(v.statusrad(tidszon: sthlm) == "TScribe – version från 12 dec 2026 (a1b2c3d).")
    }

    @Test func egnaAndringarOchSaknadeStamplar() {
        let v = Appversion(info: ["TScribeCommit": "a1b2c3d4", "TScribeCommitDatum": "2026-12-12T09:15:00+01:00",
                                  "TScribeEgnaAndringar": "true"])
        #expect(v.egnaAndringar)
        #expect(v.statusrad(tidszon: sthlm)
                == "TScribe – version från 12 dec 2026 (a1b2c3d). Byggd från en kodmapp med egna ändringar – uppdateras för hand.")
        #expect(Appversion(info: [:]).text() == "okänd version")
    }
}

/// Kontrollen i 10.8 mot ett riktigt, tillfälligt förråd och en klon av det.
@Suite struct AppkontrollTest {
    static func git(_ a: String...) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = a
        let ut = Pipe()
        p.standardOutput = ut
        p.standardError = FileHandle.nullDevice
        try p.run()
        let d = ut.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @Test func nyVersionOchIngenNy() async throws {
        let t = try TillfalligMapp()
        let ursprung = t.url.appendingPathComponent("ursprung").path
        let klon = t.url.appendingPathComponent("klon").path
        _ = try Self.git("init", "-q", "-b", "main", ursprung)
        _ = try Self.git("-C", ursprung, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "första")
        _ = try Self.git("clone", "-q", ursprung, klon)
        let byggd = try Self.git("-C", klon, "rev-parse", "HEAD")
        #expect(await Appkontroll.kontrollera(kodmapp: URL(fileURLWithPath: klon), commit: byggd) == .ingenNy)

        _ = try Self.git("-C", ursprung, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "andra")
        let ny = try Self.git("-C", ursprung, "rev-parse", "HEAD")
        let datum = try #require(ISO8601DateFormatter().date(from: try Self.git("-C", ursprung, "log", "-1", "--format=%cI")))
        #expect(await Appkontroll.kontrollera(kodmapp: URL(fileURLWithPath: klon), commit: byggd) == .ny(commit: ny, datum: datum))
    }

    @Test func kodmappSaknasOchUrsprungOatkomligt() async throws {
        let t = try TillfalligMapp()
        #expect(await Appkontroll.kontrollera(kodmapp: t.url.appendingPathComponent("finns-inte"), commit: "x") == .fel("kodmappSaknas"))
        let klon = t.url.appendingPathComponent("klon").path
        _ = try Self.git("init", "-q", "-b", "main", klon)
        _ = try Self.git("-C", klon, "remote", "add", "origin", "http://127.0.0.1:9/inget.git")
        let start = Date()
        #expect(await Appkontroll.kontrollera(kodmapp: URL(fileURLWithPath: klon), commit: "x", tidsgrans: 20) == .fel("annat"))
        #expect(Date().timeIntervalSince(start) < 25)
    }

    @Test func felutskrifterna() {
        #expect(Appkontroll.tolkaFel("fatal: could not read Username for 'https://github.com': terminal prompts disabled") == "inloggning")
        #expect(Appkontroll.tolkaFel("remote: Repository not found.\nfatal: repository 'https://github.com/x/y.git/' not found") == "inloggning")
        #expect(Appkontroll.tolkaFel("fatal: unable to access 'https://github.com/x/y.git/': Could not resolve host: github.com") == "annat")
    }
}
