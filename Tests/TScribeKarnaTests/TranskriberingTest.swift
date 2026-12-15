import AVFoundation
import Foundation
import Testing
@testable import TScribeKarna

/// whisper ger väntad text på ett känt klipp (14.2). Hoppas över, och säger det, om whisper-cli eller modellen saknas.
@Suite struct TranskriberingTest {
    static let program = WhisperAnrop.hittaProgram()

    static func kor(_ provtext: String, rost: String, modell: Modell) async throws {
        guard let program else { print("TranskriberingTest HOPPAS ÖVER: whisper-cli saknas"); return }
        guard modell.finns() else { print("TranskriberingTest HOPPAS ÖVER: \(modell.filnamn) är inte hämtad"); return }
        let t = try TillfalligMapp()
        let klipp = try Provtexter.klipp(provtext, rost: rost, i: t.url)
        let wav = t.url.appendingPathComponent("ljud-16k.wav")
        try await Omvandlare.omvandla(klipp, till: wav)
        let anrop = WhisperAnrop(program: program, modell: modell.fil(), ljud: wav, sprak: modell.sprak,
                                 utfil: t.url.appendingPathComponent("transkript"))
        final class Sett: @unchecked Sendable { var procent: [Int] = [] }
        let sett = Sett()
        let borjan = Date()
        try await Transkriberare(anrop: anrop, logg: t.url.appendingPathComponent("whisper.log")) { sett.procent.append($0) }.kor()
        let tid = Date().timeIntervalSince(borjan)

        let text = try String(contentsOf: anrop.textfil, encoding: .utf8)
        let andel = Textjamforelse.felandel(facit: try Provtexter.text(provtext), text: text)
        print(String(format: "TranskriberingTest %@: andel felaktiga ord %.3f, %.0f s, förlopp %@", provtext, andel, tid,
                     sett.procent.map(String.init).joined(separator: ",")))
        print("TranskriberingTest text: \(text.trimmingCharacters(in: .whitespacesAndNewlines))")
        #expect(andel <= 0.10)   // gränsen i 14.1, satt strax över det uppmätta värdet (Avvikelser, steg 8)

        // srt: minst ett avsnitt, tider i stigande ordning.
        let srt = try String(contentsOf: anrop.srtfil, encoding: .utf8)
        let tider = srt.components(separatedBy: "\n").filter { $0.contains(" --> ") }.map { rad -> Double in
            let start = rad.components(separatedBy: " --> ")[0]
            let d = start.split(whereSeparator: { $0 == ":" || $0 == "," }).compactMap { Double($0) }
            return d.count == 4 ? d[0] * 3600 + d[1] * 60 + d[2] + d[3] / 1000 : -1
        }
        #expect(!tider.isEmpty)
        #expect(tider == tider.sorted() && !tider.contains(-1))
    }

    @Test(.timeLimit(.minutes(10))) func svenska() async throws {
        try await Self.kor("sv-a", rost: "Alva", modell: .svenska)
    }

    @Test(.timeLimit(.minutes(10))) func engelska() async throws {
        try await Self.kor("en", rost: "Samantha", modell: .engelska)
    }
}
