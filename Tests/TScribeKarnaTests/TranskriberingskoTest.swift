import Foundation
import Testing
@testable import TScribeKarna

/// Kön (7.2) med en låtsad transkriberare som tar en halv sekund per jobb.
@MainActor
@Suite struct TranskriberingskoTest {
    final class Latsas {
        var samtidigt = 0
        var mestSamtidigt = 0
        var startade: [String] = []
        var utfall: [(String, Jobbutfall)] = []
        var sett: [(String, String, String?)] = []   // mapp, språk, prompt
        var misslyckas: Set<String> = []
        var avbruten = false
    }

    static func ko(_ l: Latsas) -> Transkriberingsko {
        let k = Transkriberingsko(utfor: { jobb in
            let namn = jobb.mapp.lastPathComponent
            l.startade.append(namn)
            l.sett.append((namn, jobb.sprak, jobb.prompt))
            l.samtidigt += 1
            l.mestSamtidigt = max(l.mestSamtidigt, l.samtidigt)
            l.avbruten = false
            for _ in 0..<10 {
                try? await Task.sleep(nanoseconds: 50_000_000)
                if l.avbruten { break }
            }
            l.samtidigt -= 1
            if l.avbruten { return .avbruten }
            return l.misslyckas.contains(namn) ? .misslyckad : .klar
        }, avbrytPagaende: { l.avbruten = true })
        k.vidUtfall = { j, u in l.utfall.append((j.mapp.lastPathComponent, u)) }
        return k
    }

    static func jobb(_ namn: String, sprak: String = "sv", prompt: String? = nil) -> Kojobb {
        Kojobb(mapp: URL(fileURLWithPath: "/tmp/\(namn)"), sprak: sprak, prompt: prompt)
    }

    static func vantaTom(_ k: Transkriberingsko) async {
        for _ in 0..<200 where !k.arTom { try? await Task.sleep(nanoseconds: 50_000_000) }
    }

    @Test func iTurOchOrdningEttITaget() async {
        let l = Latsas(), k = Self.ko(l)
        k.laggTill(Self.jobb("A")); k.laggTill(Self.jobb("B")); k.laggTill(Self.jobb("C"))
        #expect(k.alla.count == 3)
        await Self.vantaTom(k)
        #expect(l.utfall.map(\.0) == ["A", "B", "C"])
        #expect(l.utfall.allSatisfy { $0.1 == .klar })
        #expect(l.mestSamtidigt == 1)
    }

    /// Medan whisper uppdateras står kön still; jobben väntar och körs sedan i ordning (6.7).
    @Test func pausadKoVantar() async {
        let l = Latsas(), k = Self.ko(l)
        k.pausad = true
        k.laggTill(Self.jobb("A")); k.laggTill(Self.jobb("B"))
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(l.startade.isEmpty)
        #expect(k.vantande.count == 2)
        k.pausad = false
        await Self.vantaTom(k)
        #expect(l.utfall.map(\.0) == ["A", "B"])
    }

    @Test func felSlapperFramNasta() async {
        let l = Latsas(), k = Self.ko(l)
        l.misslyckas = ["A"]
        k.laggTill(Self.jobb("A")); k.laggTill(Self.jobb("B"))
        await Self.vantaTom(k)
        #expect(l.utfall.map(\.0) == ["A", "B"])
        #expect(l.utfall.map(\.1) == [.misslyckad, .klar])
    }

    @Test func avbrytSlapperFramNasta() async {
        let l = Latsas(), k = Self.ko(l)
        k.laggTill(Self.jobb("A")); k.laggTill(Self.jobb("B"))
        try? await Task.sleep(nanoseconds: 150_000_000)
        #expect(k.pagaende?.mapp.lastPathComponent == "A")
        k.avbryt()
        await Self.vantaTom(k)
        #expect(l.utfall.map(\.0) == ["A", "B"])
        #expect(l.utfall.map(\.1) == [.avbruten, .klar])
    }

    @Test func avbrytAllaTommerKon() async {
        let l = Latsas(), k = Self.ko(l)
        k.laggTill(Self.jobb("A")); k.laggTill(Self.jobb("B")); k.laggTill(Self.jobb("C"))
        try? await Task.sleep(nanoseconds: 150_000_000)
        k.avbrytAlla()
        await Self.vantaTom(k)
        #expect(l.startade == ["A"])
        #expect(Set(l.utfall.map(\.0)) == ["A", "B", "C"])
        #expect(l.utfall.allSatisfy { $0.1 == .avbruten })
        #expect(k.arTom)
    }

    @Test func jobbetBehallerSprakOchPrompt() async {
        let l = Latsas(), k = Self.ko(l)
        var sprak = "sv", prompt: String? = "Namn och termer: A."
        k.laggTill(Self.jobb("A", sprak: sprak, prompt: prompt))
        k.laggTill(Self.jobb("B", sprak: sprak, prompt: prompt))
        sprak = "en"; prompt = nil   // inställningen ändras efteråt
        k.laggTill(Self.jobb("C", sprak: sprak, prompt: prompt))
        await Self.vantaTom(k)
        #expect(l.sett.map(\.1) == ["sv", "sv", "en"])
        #expect(l.sett.map(\.2) == ["Namn och termer: A.", "Namn och termer: A.", nil])
    }
}
