import Foundation
import Testing
@testable import TScribeKarna

@Suite struct OrdlistaTest {
    @Test func prompten() {
        #expect(Ordlista.prompt("Anna Lindqvist, EBITA") == "Namn och termer: Anna Lindqvist, EBITA.")
        #expect(Ordlista.prompt("  Anna Lindqvist, EBITA.  ") == "Namn och termer: Anna Lindqvist, EBITA.")
        #expect(Ordlista.prompt("Anna,\nEBITA,") == "Namn och termer: Anna, EBITA.")
        #expect(Ordlista.prompt("") == nil)
        #expect(Ordlista.prompt("  \n ") == nil)
        #expect(Ordlista.prompt(nil) == nil)
    }

    @Test func langdgrans() {
        let lang = String(repeating: "Namn, ", count: 200)
        #expect(Ordlista.rensa(lang).count == Ordlista.maxTecken)
    }

    @Test func varningenILoggen() {
        #expect(Ordlista.kortades(whisperlogg: "whisper_full_with_state: initial prompt is too long (300), using last 223 tokens"))
        #expect(!Ordlista.kortades(whisperlogg: "whisper_full_with_state: progress = 50%"))
    }
}
