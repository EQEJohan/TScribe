import AVFoundation
import Foundation
import Testing
@testable import TScribeKarna

/// Ompackningen till m4a (14.2): samma längd (±1 sekund), läsbar, och inspelning.mov borta.
@Suite struct OmpackningTest {
    @Test func ordentligtStangdFil() async throws {
        let t = try TillfalligMapp()
        let klipp = try Provtexter.klipp("sv-a", rost: "Alva", i: t.url)
        let mapp = try t.mapp("stangd")
        let pcm = try Ljudverktyg.lasSomFangst(klipp)
        let s = try Filskrivare(mapp: mapp)
        var pos: AVAudioFramePosition = 0
        while pos < AVAudioFramePosition(pcm.frameLength) {
            let n = min(1024, AVAudioFrameCount(AVAudioFramePosition(pcm.frameLength) - pos))
            s.skriv(try Ljudverktyg.buffert(pcm, fran: pos, antal: n, tid: CMTime(value: pos, timescale: 48_000)))
            pos += AVAudioFramePosition(n)
            if pos % 48_000 < 1024 { try await Task.sleep(for: .milliseconds(20)) }
        }
        try await s.stang()
        let fore = try await Ljudverktyg.mat(s.fil)

        let r = try await Ompackare.packaOm(mapp: mapp)
        let efter = try await Ljudverktyg.mat(r.m4a)
        print("OmpackningTest: .mov \(fore.langd) s, .m4a \(efter.langd) s, omkodad: \(r.kodadesOm)")
        #expect(abs(efter.langd - fore.langd) <= 1)
        #expect(abs(efter.lastaSekunder - fore.lastaSekunder) <= 1)
        #expect(efter.effektivDB > -40)
        #expect(!FileManager.default.fileExists(atPath: s.fil.path))
        #expect(Inspelningsmapp.lage(mapp) == .avbruten)   // ljud.m4a utan transkript
    }

    @Test(.timeLimit(.minutes(2))) func avbrutenFil() async throws {
        let t = try TillfalligMapp()
        let klipp = try Provtexter.klipp("sv-a", rost: "Alva", i: t.url)
        let mapp = try t.mapp("krasch")
        let p = Process()
        p.executableURL = KraschTest.skrivprov
        p.arguments = ["skriv", klipp.path, mapp.path]
        let ror = Pipe()
        p.standardOutput = ror
        try p.run()
        #expect(try await KraschTest.forstaRad(ror.fileHandleForReading, sekunder: 60) == "SKRIVET 20")
        kill(p.processIdentifier, SIGKILL)
        p.waitUntilExit()
        let fore = try await Ljudverktyg.mat(mapp.appendingPathComponent(Inspelningsmapp.inspelning))

        let r = try await Ompackare.packaOm(mapp: mapp)
        let efter = try await Ljudverktyg.mat(r.m4a)
        print("OmpackningTest (avbruten): .mov \(fore.langd) s, .m4a \(efter.langd) s, omkodad: \(r.kodadesOm)")
        #expect(abs(efter.langd - fore.langd) <= 1)
        #expect(efter.langd >= 14)
        #expect(!FileManager.default.fileExists(atPath: mapp.appendingPathComponent(Inspelningsmapp.inspelning).path))
    }

    @Test func utanKallaKastas() async throws {
        let t = try TillfalligMapp()
        await #expect(throws: Ompackare.Fel.kallanSaknas) { _ = try await Ompackare.packaOm(mapp: try t.mapp("tom")) }
    }
}
