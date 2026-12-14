import AVFoundation
import Foundation
import Testing
@testable import TScribeKarna

@Suite struct TystnadsvaktTest {
    /// 25 sekunder tysta buffertar: vakten ska ha slagit till efter 20, inte före (steg 4).
    @Test func filskrivarenSlarLarmEfter20SekunderTystnad() async throws {
        let t = try TillfalligMapp()
        let tyst = AVAudioPCMBuffer(pcmFormat: Ljudverktyg.fangstformat, frameCapacity: 48_000 * 25)!
        tyst.frameLength = 48_000 * 25   // nollor
        final class Handelser: @unchecked Sendable { var lista: [(Double, Bool)] = [] }
        let h = Handelser()
        nonisolated(unsafe) var skriven = 0.0
        let s = try Filskrivare(mapp: try t.mapp("tyst")) { tyst in h.lista.append((skriven, tyst)) }
        var pos: AVAudioFramePosition = 0
        while pos < AVAudioFramePosition(tyst.frameLength) {
            let n = min(1024, AVAudioFrameCount(AVAudioFramePosition(tyst.frameLength) - pos))
            let b = try Ljudverktyg.buffert(tyst, fran: pos, antal: n, tid: CMTime(value: pos, timescale: 48_000))
            let foreSlut = Double(pos + AVAudioFramePosition(n)) / 48_000
            skriven = foreSlut
            if foreSlut < 20 - 0.03 { #expect(!s.tyst, "slog till för tidigt vid \(foreSlut) s") }
            s.skriv(b)
            pos += AVAudioFramePosition(n)
            if pos % 48_000 < 1024 { try await Task.sleep(for: .milliseconds(5)) }
        }
        #expect(s.tyst)
        #expect(s.tystnadHarSlagitTill)
        #expect(h.lista.count == 1)
        if let forsta = h.lista.first {
            #expect(forsta.1 == true)
            #expect(abs(forsta.0 - 20) < 0.1)
        }
        try await s.stang()
    }

    @Test func ljudNollstallerVakten() {
        var v = Tystnadsvakt()
        var r = false
        r = v.buffert(tid: 0, langd: 10, niva: -80); #expect(!r)
        r = v.buffert(tid: 10, langd: 10, niva: -80); #expect(r)    // 20 s tyst: slår till
        #expect(v.tyst)
        r = v.buffert(tid: 20, langd: 1, niva: -20); #expect(!r)    // ljud igen
        #expect(!v.tyst)
        #expect(v.harSlagitTill)
        r = v.buffert(tid: 21, langd: 19.5, niva: -90); #expect(!r) // 19,5 s: inte än
        r = v.buffert(tid: 40.5, langd: 1, niva: -90); #expect(!r)  // 20,5 s: tyst igen, men ingen ny notis
        #expect(v.tyst)
    }

    @Test func nivanMats() throws {
        let pcm = AVAudioPCMBuffer(pcmFormat: Ljudverktyg.fangstformat, frameCapacity: 1024)!
        pcm.frameLength = 1024
        for k in 0..<2 { for i in 0..<1024 { pcm.floatChannelData![k][i] = 0.1 } }
        let b = try Ljudverktyg.buffert(pcm, fran: 0, antal: 1024, tid: .zero)
        #expect(abs(Tystnadsvakt.niva(b) - (-20)) < 0.01)
        pcm.frameLength = 1024
        for k in 0..<2 { for i in 0..<1024 { pcm.floatChannelData![k][i] = 0 } }
        let tyst = try Ljudverktyg.buffert(pcm, fran: 0, antal: 1024, tid: .zero)
        #expect(Tystnadsvakt.niva(tyst) == -.infinity)
    }
}
