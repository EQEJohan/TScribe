import AVFoundation
import Foundation
import Testing
@testable import TScribeKarna

/// Omvandlingen till 16 kHz mono (14.2), och jämförelsen mot afconvert (steg 6).
@Suite struct OmvandlingTest {
    /// Gör en riktig ljud.m4a som appen gör den: Filskrivare, sedan Ompackare.
    static func ljudM4a(i t: TillfalligMapp) async throws -> URL {
        let klipp = try Provtexter.klipp("sv-a", rost: "Alva", i: t.url)
        let mapp = try t.mapp("inspelning")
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
        return try await Ompackare.packaOm(mapp: mapp).m4a
    }

    @Test func formatLangdOchNiva() async throws {
        let t = try TillfalligMapp()
        let m4a = try await Self.ljudM4a(i: t)
        let wav = m4a.deletingLastPathComponent().appendingPathComponent(Inspelningsmapp.ljud16k)
        let borjan = Date()
        let skriven = try await Omvandlare.omvandla(m4a, till: wav)
        let tid = Date().timeIntervalSince(borjan)

        let fil = try AVAudioFile(forReading: wav)
        let f = fil.fileFormat
        #expect(f.sampleRate == 16_000)
        #expect(f.channelCount == 1)
        #expect(f.streamDescription.pointee.mBitsPerChannel == 16)
        #expect(f.streamDescription.pointee.mFormatFlags & kAudioFormatFlagIsFloat == 0)
        let wavLangd = Double(fil.length) / 16_000
        let kalla = try await Ljudverktyg.mat(m4a)
        print("OmvandlingTest: m4a \(kalla.langd) s, wav \(wavLangd) s, på \(tid) s")
        #expect(abs(wavLangd - kalla.langd) <= 1)
        #expect(abs(wavLangd - skriven) < 0.01)
        let niva = try await Ljudverktyg.mat(wav)
        #expect(niva.effektivDB > -40)
    }

    /// Facit: samma fil omvandlad med afconvert (avsnitt 5) ska ha samma längd som appens.
    @Test func sammaLangdSomAfconvert() async throws {
        let t = try TillfalligMapp()
        let m4a = try await Self.ljudM4a(i: t)
        let egen = t.url.appendingPathComponent("egen.wav")
        let facit = t.url.appendingPathComponent("facit.wav")
        try await Omvandlare.omvandla(m4a, till: egen)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        p.arguments = ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", m4a.path, facit.path]
        try p.run(); p.waitUntilExit()
        #expect(p.terminationStatus == 0)
        let a = try AVAudioFile(forReading: egen), b = try AVAudioFile(forReading: facit)
        let la = Double(a.length) / 16_000, lb = Double(b.length) / 16_000
        print("OmvandlingTest: egen \(la) s, afconvert \(lb) s, \(b.fileFormat)")
        #expect(abs(la - lb) <= 0.1)
        #expect(b.fileFormat.sampleRate == 16_000 && b.fileFormat.channelCount == 1)
    }

    @Test func felTarBortHalvfardigFil() async throws {
        let t = try TillfalligMapp()
        let trasig = t.url.appendingPathComponent("trasig.m4a")
        try Data("inte ljud".utf8).write(to: trasig)
        let ut = t.url.appendingPathComponent("ut.wav")
        await #expect(throws: (any Error).self) { try await Omvandlare.omvandla(trasig, till: ut) }
        #expect(!FileManager.default.fileExists(atPath: ut.path))
    }
}
