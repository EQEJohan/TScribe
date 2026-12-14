import AVFoundation
import Foundation
import Testing
@testable import TScribeKarna

/// Ljudfilen går att spela efter att skrivaren tvångsavslutats (14.2).
@Suite struct KraschTest {
    static let paketrot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static var skrivprov: URL { paketrot.appendingPathComponent(".build/debug/TScribeSkrivprov") }

    @Test(.timeLimit(.minutes(2))) func filenGarAttLasaEfterSIGKILL() async throws {
        let t = try TillfalligMapp()
        let klipp = try Provtexter.klipp("sv-a", rost: "Alva", i: t.url)
        let mapp = try t.mapp("2026-12-14_14.32")

        let p = Process()
        p.executableURL = Self.skrivprov
        p.arguments = ["skriv", klipp.path, mapp.path]
        let ror = Pipe()
        p.standardOutput = ror
        try p.run()
        // Vänta på "SKRIVET 20", högst 60 sekunder.
        let rad = try await Self.forstaRad(ror.fileHandleForReading, sekunder: 60)
        #expect(rad == "SKRIVET 20")
        kill(p.processIdentifier, SIGKILL)
        p.waitUntilExit()
        #expect(p.terminationReason == .uncaughtSignal)

        let fil = mapp.appendingPathComponent(Inspelningsmapp.inspelning)
        let m = try await Ljudverktyg.mat(fil)
        print("KraschTest: längd \(m.langd) s, läst \(m.lastaSekunder) s, \(m.effektivDB) dBFS")
        #expect(m.langd >= 14)
        #expect(m.lastaSekunder >= 14)
        #expect(m.effektivDB > -40)
        #expect(Inspelningsmapp.lage(mapp) == .avbruten)
    }

    @Test func ordentligtStangdFilHarHelaLangden() async throws {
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
            // Skrivaren väntar sig verklig takt; släpp fram kodaren då och då.
            if pos % (48_000) < 1024 { try await Task.sleep(for: .milliseconds(20)) }
        }
        try await s.stang()
        let klippets = Double(pcm.frameLength) / 48_000
        let m = try await Ljudverktyg.mat(s.fil)
        #expect(s.tappadeBuffertar == 0)
        #expect(abs(m.langd - klippets) < 1)
        #expect(abs(s.langd - klippets) < 0.1)
    }

    @Test func utanLjudBlirIngenFil() async throws {
        let t = try TillfalligMapp()
        let s = try Filskrivare(mapp: try t.mapp("tyst"))
        await #expect(throws: Filskrivare.Fel.self) { try await s.stang() }
        #expect(!FileManager.default.fileExists(atPath: s.fil.path))
    }

    static func forstaRad(_ h: FileHandle, sekunder: Double) async throws -> String? {
        try await withThrowingTaskGroup(of: String?.self) { g in
            g.addTask {
                var data = Data()
                for try await byte in h.bytes {
                    if byte == UInt8(ascii: "\n") { break }
                    data.append(byte)
                }
                return String(decoding: data, as: UTF8.self)
            }
            g.addTask { try await Task.sleep(for: .seconds(sekunder)); return nil }
            let r = try await g.next()!
            g.cancelAll()
            return r
        }
    }
}
