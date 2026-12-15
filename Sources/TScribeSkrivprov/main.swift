import AVFoundation
import TScribeKarna

// Hjälpprogram för KraschTest (14.2) och för kedjeprovet.
//
//   TScribeSkrivprov skriv <klipp.aiff> <mapp>
//       Matar Filskrivare med klippet i en slinga, i verklig takt. Skriver "SKRIVET 20" på stdout
//       när 20 sekunder är skrivna, och fortsätter tills processen dödas (högst 120 sekunder).
//   TScribeSkrivprov jamfor <facit.txt> <transkript.txt>
//       Skriver "ANDEL <andel felaktiga ord>" (14.1).
//   TScribeSkrivprov mat <ljudfil>
//       Skriver "LANGD <s> LAST <s> DB <dBFS>" eller "FEL <text>" med avslutskod 1.

setvbuf(stdout, nil, _IOLBF, 0)
let a = CommandLine.arguments

func skriv(klipp: URL, mapp: URL) throws {
    let pcm = try Ljudverktyg.lasSomFangst(klipp)
    let skrivare = try Filskrivare(mapp: mapp)
    let bit: AVAudioFrameCount = 1024
    let takt = 48_000.0
    let start = Date()
    var skrivet: Int64 = 0
    var meddelat = false
    while true {
        var pos: AVAudioFramePosition = 0
        while pos < AVAudioFramePosition(pcm.frameLength) {
            let n = min(bit, AVAudioFrameCount(AVAudioFramePosition(pcm.frameLength) - pos))
            let b = try Ljudverktyg.buffert(pcm, fran: pos, antal: n, tid: CMTime(value: skrivet, timescale: 48_000))
            skrivare.skriv(b)
            pos += AVAudioFramePosition(n)
            skrivet += Int64(n)
            let sekunder = Double(skrivet) / takt
            if !meddelat && sekunder >= 20 { print("SKRIVET 20"); meddelat = true }
            if sekunder >= 120 { exit(0) }
            let vanta = sekunder - Date().timeIntervalSince(start)
            if vanta > 0 { Thread.sleep(forTimeInterval: vanta) }
        }
    }
}

switch (a.count, a.count > 1 ? a[1] : "") {
case (4, "skriv"):
    do { try skriv(klipp: URL(fileURLWithPath: a[2]), mapp: URL(fileURLWithPath: a[3])) }
    catch { print("FEL \(error)"); exit(1) }
case (4, "jamfor-borjan"):
    // Som jamfor, men mot lika många ord ur facits början som transkriptet har (dodad, 14.3).
    do {
        let text = try String(contentsOfFile: a[3], encoding: .utf8)
        let facit = Textjamforelse.ord(try String(contentsOfFile: a[2], encoding: .utf8))
            .prefix(Textjamforelse.ord(text).count).joined(separator: " ")
        print(String(format: "ANDEL %.3f", Textjamforelse.felandel(facit: facit, text: text)))
    } catch { print("FEL \(error)"); exit(1) }
case (4, "jamfor"):
    do {
        let facit = try String(contentsOfFile: a[2], encoding: .utf8)
        let text = try String(contentsOfFile: a[3], encoding: .utf8)
        print(String(format: "ANDEL %.3f", Textjamforelse.felandel(facit: facit, text: text)))
    } catch { print("FEL \(error)"); exit(1) }
case (3, "mat"):
    let sem = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var kod: Int32 = 0
    Task {
        do {
            let m = try await Ljudverktyg.mat(URL(fileURLWithPath: a[2]))
            print(String(format: "LANGD %.2f LAST %.2f DB %.1f", m.langd, m.lastaSekunder, m.effektivDB))
        } catch { print("FEL \(error.localizedDescription)"); kod = 1 }
        sem.signal()
    }
    sem.wait()
    exit(kod)
default:
    FileHandle.standardError.write(Data("användning: TScribeSkrivprov skriv <klipp> <mapp> | mat <fil>\n".utf8))
    exit(2)
}
