import Foundation
import Testing
@testable import TScribeKarna

@Suite struct MappnamnTest {
    let sthlm = TimeZone(identifier: "Europe/Stockholm")!
    // 2026-12-14 14:32 i Stockholm (13:32 UTC)
    let start = Date(timeIntervalSince1970: 1_797_255_120)

    @Test func startnamnArDatumOchKlockslag() {
        #expect(Mappnamn.startnamn(start, tidszon: sthlm) == "2026-12-14_14.32")
    }

    @Test func nollorFylls() {
        let tidig = Date(timeIntervalSince1970: 1_767_229_500) // 2026-01-01 02:05 i Stockholm
        #expect(Mappnamn.startnamn(tidig, tidszon: sthlm) == "2026-01-01_02.05")
    }

    @Test func namnetLaggsEfterDatumet() {
        #expect(Mappnamn.namn(start: start, namn: "Bolaget Q3", tidszon: sthlm) == "2026-12-14_Bolaget Q3")
    }

    @Test func tomtNamnGerKlockslaget() {
        #expect(Mappnamn.namn(start: start, namn: nil, tidszon: sthlm) == "2026-12-14_14.32")
        #expect(Mappnamn.namn(start: start, namn: "", tidszon: sthlm) == "2026-12-14_14.32")
        #expect(Mappnamn.namn(start: start, namn: "   ", tidszon: sthlm) == "2026-12-14_14.32")
    }

    @Test func snedstreckOchKolonBlirBindestreck() {
        #expect(Mappnamn.rensa("Prov/ett") == "Prov-ett")
        #expect(Mappnamn.rensa("Q3: rapport/del 2") == "Q3- rapport-del 2")
        #expect(Mappnamn.namn(start: start, namn: "Prov/ett", tidszon: sthlm) == "2026-12-14_Prov-ett")
    }

    @Test func blankteckenIBorjanOchSlutetTasBort() {
        #expect(Mappnamn.rensa("  Bolaget AB \n") == "Bolaget AB")
    }

    @Test func hogst80Tecken() {
        let langt = String(repeating: "å", count: 100)
        #expect(Mappnamn.rensa(langt).count == 80)
        #expect(Mappnamn.rensa(String(repeating: "a", count: 79) + " b").count <= 80)
        // Ett blanktecken som hamnar sist efter kortningen tas också bort.
        #expect(Mappnamn.rensa(String(repeating: "a", count: 79) + " bcd") == String(repeating: "a", count: 79))
    }

    @Test func krockGerTillagg() throws {
        let t = try TillfalligMapp()
        #expect(Mappnamn.ledigt("2026-12-14_Prov", i: t.url) == "2026-12-14_Prov")
        try t.mapp("2026-12-14_Prov")
        #expect(Mappnamn.ledigt("2026-12-14_Prov", i: t.url) == "2026-12-14_Prov 2")
        try t.mapp("2026-12-14_Prov 2")
        #expect(Mappnamn.ledigt("2026-12-14_Prov", i: t.url) == "2026-12-14_Prov 3")
    }

    @Test func mappenSomDopsOmKrockarInteMedSigSjalv() throws {
        let t = try TillfalligMapp()
        let egen = try t.mapp("2026-12-14_Prov")
        #expect(Mappnamn.ledigt("2026-12-14_Prov", i: t.url, utom: egen) == "2026-12-14_Prov")
    }
}
