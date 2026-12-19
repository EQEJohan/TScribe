import Foundation
import Testing
@testable import TScribeKarna

@Suite struct WhisperAnropTest {
    let anrop = WhisperAnrop(program: URL(fileURLWithPath: "/opt/homebrew/bin/whisper-cli"),
                             modell: URL(fileURLWithPath: "/m/kb-whisper-large.bin"),
                             ljud: URL(fileURLWithPath: "/a b/ljud-16k.wav"),
                             sprak: "sv", utfil: URL(fileURLWithPath: "/a b/transkript"))

    @Test func svenskaUtanOrdlista() {
        #expect(anrop.argument == ["-m", "/m/kb-whisper-large.bin", "-f", "/a b/ljud-16k.wav", "-l", "sv",
                                   "-t", "6", "-bs", "5", "-bo", "5", "-otxt", "-osrt",
                                   "-of", "/a b/transkript", "-pp", "-mc", "0"])
        #expect(anrop.textfil.path == "/a b/transkript.txt")
        #expect(anrop.srtfil.path == "/a b/transkript.srt")
    }

    @Test func engelskaMedOrdlista() {
        var a = anrop
        a.sprak = "en"
        a.modell = URL(fileURLWithPath: "/m/whisper-large-v3.bin")
        a.prompt = "Namn och termer: Anna \"Lindqvist\", EBITA."
        #expect(a.argument.suffix(5) == ["-mc", "24", "--prompt", "Namn och termer: Anna \"Lindqvist\", EBITA.", "--carry-initial-prompt"])
        #expect(a.argument[5] == "en")
        a.bararPrompt = false
        #expect(a.argument.last == "Namn och termer: Anna \"Lindqvist\", EBITA.")
        a.prompt = ""
        #expect(!a.argument.contains("--prompt"))
        #expect(a.argument.suffix(2) == ["-mc", "0"])
    }

    /// Taket för textsammanhanget: 0 utan ordlista, annars plats för prompten och inte mer.
    @Test func kontexttak() {
        #expect(WhisperAnrop.kontexttak(nil) == 0)
        #expect(WhisperAnrop.kontexttak("") == 0)
        #expect(WhisperAnrop.kontexttak(String(repeating: "a", count: 72)) == 41)
        #expect(WhisperAnrop.kontexttak(String(repeating: "å", count: 520)) == 224)
    }

    @Test func forloppsrader() {
        #expect(WhisperAnrop.forlopp("whisper_print_progress_callback: progress =  42%") == 42)
        #expect(WhisperAnrop.forlopp("progress = 100%") == 100)
        #expect(WhisperAnrop.forlopp("progress =   5%") == 5)
        #expect(WhisperAnrop.forlopp("whisper_init_from_file: loading model") == nil)
        #expect(WhisperAnrop.forlopp("progress = mycket%") == nil)
        #expect(WhisperAnrop.forlopp("progress = 140%") == nil)
    }

    @Test func sokordning() {
        let d = UserDefaults(suiteName: "tscribe-test-\(UUID().uuidString)")!
        #expect(WhisperAnrop.hittaProgram(installningar: d, finns: { $0 == "/usr/local/bin/whisper-cli" })?.path == "/usr/local/bin/whisper-cli")
        #expect(WhisperAnrop.hittaProgram(installningar: d, finns: { _ in true })?.path == "/opt/homebrew/bin/whisper-cli")
        d.set("/x/reserv", forKey: "whisperReserv")
        #expect(WhisperAnrop.hittaProgram(installningar: d, finns: { _ in true })?.path == "/x/reserv")
        d.set("/x/egen", forKey: "whisperSokvag")
        #expect(WhisperAnrop.hittaProgram(installningar: d, finns: { _ in true })?.path == "/x/egen")
        #expect(WhisperAnrop.hittaProgram(installningar: d, finns: { _ in false }) == nil)
        // Utan de fasta platserna (provläge, steg 15) räknas bara inställningarna.
        #expect(WhisperAnrop.hittaProgram(sokvag: "/finns/inte", reserv: nil, fastaPlatser: false,
                                          finns: { $0.hasPrefix("/opt/homebrew") }) == nil)
        #expect(WhisperAnrop.hittaProgram(sokvag: "/finns/inte", reserv: nil,
                                          finns: { $0.hasPrefix("/opt/homebrew") })?.path == "/opt/homebrew/bin/whisper-cli")
    }

    @Test func textjamforelse() {
        #expect(Textjamforelse.ord("Hej, Världen!  Det är   bra.") == ["hej", "världen", "det", "är", "bra"])
        #expect(Textjamforelse.felandel(facit: "ett två tre fyra", text: "Ett, två tre fyra.") == 0)
        #expect(Textjamforelse.felandel(facit: "ett två tre fyra", text: "ett tre fyra fem") == 0.5)
        #expect(Textjamforelse.felandel(facit: "ett två", text: "") == 1)
    }
}
