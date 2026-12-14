import Foundation
import Testing
@testable import TScribeKarna

/// Kontrollen av en hämtad fil (6.2): fel storlek och fel inledning avvisas. Ingen hämtning över nätet.
@Suite struct ModellkontrollTest {
    func fil(_ innehall: Data, i t: TillfalligMapp) throws -> URL {
        let u = t.url.appendingPathComponent("modell.bin")
        try innehall.write(to: u)
        return u
    }

    @Test func helFilGodkanns() throws {
        let t = try TillfalligMapp()
        let u = try fil(Data("lmgg".utf8) + Data(count: 96), i: t)
        try Modellkontroll.kontrollera(u, vantadStorlek: 100)
    }

    @Test func felStorlekAvvisas() throws {
        let t = try TillfalligMapp()
        let u = try fil(Data("lmgg".utf8) + Data(count: 50), i: t)
        #expect(throws: Modellkontroll.Fel.felStorlek(fil: 54, vantad: 100)) {
            try Modellkontroll.kontrollera(u, vantadStorlek: 100)
        }
        #expect(throws: Modellkontroll.Fel.felStorlek(fil: 54, vantad: -1)) {
            try Modellkontroll.kontrollera(u, vantadStorlek: -1)
        }
    }

    @Test func felInledningAvvisas() throws {
        let t = try TillfalligMapp()
        let u = try fil(Data("<htm".utf8) + Data(count: 96), i: t)
        #expect(throws: Modellkontroll.Fel.felInledning("<htm")) {
            try Modellkontroll.kontrollera(u, vantadStorlek: 100)
        }
    }

    @Test func saknadFilAvvisas() throws {
        let t = try TillfalligMapp()
        #expect(throws: Modellkontroll.Fel.kanInteLasa) {
            try Modellkontroll.kontrollera(t.url.appendingPathComponent("finns-inte"), vantadStorlek: 1)
        }
    }

    @Test func utrymmetKravsModellPlusEnGB() throws {
        try Modellhamtare.kontrolleraUtrymme(behovs: 3_000_000_000, ledigt: 4_000_000_000)
        #expect(throws: Modellhamtare.Fel.self) {
            try Modellhamtare.kontrolleraUtrymme(behovs: 3_000_000_000, ledigt: 3_999_999_999)
        }
    }
}
