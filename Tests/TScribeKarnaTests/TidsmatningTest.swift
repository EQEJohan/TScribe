import AVFoundation
import Foundation
import Testing
@testable import TScribeKarna

/// Förhandsmätning utan fångst (steg 9): 30 minuter tal gjort av upprepat klipp-sv.aiff, omvandlat och kört
/// genom Transkriberare. Tar flera minuter och körs därför bara när TSCRIBE_TIDSMATNING=1 är satt:
///
///     TSCRIBE_TIDSMATNING=1 skript/test.sh --filter TidsmatningTest
@Suite struct TidsmatningTest {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TSCRIBE_TIDSMATNING"] == "1"),
          .timeLimit(.minutes(30)))
    func trettioMinuter() async throws {
        guard let program = WhisperAnrop.hittaProgram(), Modell.svenska.finns() else {
            print("TidsmatningTest HOPPAS ÖVER: whisper-cli eller den svenska modellen saknas"); return
        }
        let t = try TillfalligMapp()
        let klipp = try Provtexter.klipp("sv-a", rost: "Alva", i: t.url)
        let kort = t.url.appendingPathComponent("kort.wav")
        try await Omvandlare.omvandla(klipp, till: kort)
        let in_ = try AVAudioFile(forReading: kort)
        let pcm = AVAudioPCMBuffer(pcmFormat: in_.processingFormat, frameCapacity: AVAudioFrameCount(in_.length))!
        try in_.read(into: pcm)
        let wav = t.url.appendingPathComponent("ljud-16k.wav")
        var langd = 0.0
        do {   // filen stängs, och dess huvud skrivs klart, när `ut` försvinner i slutet av blocket
            let ut = try AVAudioFile(forWriting: wav, settings: in_.fileFormat.settings,
                                     commonFormat: in_.processingFormat.commonFormat, interleaved: in_.processingFormat.isInterleaved)
            while langd < 30 * 60 {
                try ut.write(from: pcm)
                langd += Double(pcm.frameLength) / in_.processingFormat.sampleRate
            }
        }
        let anrop = WhisperAnrop(program: program, modell: Modell.svenska.fil(), ljud: wav, sprak: "sv",
                                 utfil: t.url.appendingPathComponent("transkript"))
        let logg = t.url.appendingPathComponent("whisper.log")
        let borjan = Date()
        try await Transkriberare(anrop: anrop, logg: logg).kor()
        let tid = Date().timeIntervalSince(borjan)
        let prestanda = (try? String(contentsOf: logg, encoding: .utf8))?
            .components(separatedBy: "\n").filter { $0.contains("total time") || $0.contains("load time") || $0.contains("encode time") || $0.contains("decode time") || $0.contains("batchd time") } ?? []
        print(String(format: "TidsmatningTest: %.1f min tal transkriberat på %.1f min (%.2f × realtid), %@",
                     langd / 60, tid / 60, tid / langd, anrop.argument.dropFirst(6).prefix(6).joined(separator: " ")))
        for rad in prestanda { print("TidsmatningTest whisper: \(rad.trimmingCharacters(in: .whitespaces))") }
        #expect(tid < 10 * 60, "30 minuter tal tog mer än 10 minuter – följ ordningen i 6.6")
    }
}
