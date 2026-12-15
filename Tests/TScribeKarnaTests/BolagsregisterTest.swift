import Foundation
import Testing
@testable import TScribeKarna

@Suite struct BolagsregisterTest {
    @Test func sparasOchLasesIgen() throws {
        let t = try TillfalligMapp()
        let fil = t.url.appendingPathComponent("ordlistor.json")
        let r = Bolagsregister(fil: fil)
        #expect(r.bolag.isEmpty)
        try r.anvand(namn: "Bolaget AB", ordlista: "Anna Lindqvist, EBITA", tid: Date(timeIntervalSince1970: 100))
        try r.anvand(namn: "Andra AB", ordlista: "", tid: Date(timeIntervalSince1970: 200))
        let igen = Bolagsregister(fil: fil)
        #expect(igen.bolag.count == 2)
        #expect(igen.hitta("bolaget ab ")?.ordlista == "Anna Lindqvist, EBITA")
        #expect(igen.hitta("Andra AB")?.ordlista == "")   // ett tomt bolag sparas ändå
        #expect(igen.namnSenastForst == ["Andra AB", "Bolaget AB"])
        let json = try String(contentsOf: fil, encoding: .utf8)
        #expect(json.contains("\"senastAnvand\" : \"1970-01-01T00:01:40Z\""))
        // Ingen tillfällig fil ligger kvar.
        #expect(try FileManager.default.contentsOfDirectory(atPath: t.url.path) == ["ordlistor.json"])
    }

    @Test func sammaBolagOavsettStavning() throws {
        let t = try TillfalligMapp()
        let r = Bolagsregister(fil: t.url.appendingPathComponent("ordlistor.json"))
        try r.anvand(namn: "  Bolaget AB ", ordlista: "ett", tid: Date(timeIntervalSince1970: 1))
        try r.anvand(namn: "bolaget ab", ordlista: "två", tid: Date(timeIntervalSince1970: 2))
        #expect(r.bolag.count == 1)
        #expect(r.bolag[0].namn == "Bolaget AB")       // stavningen från första gången
        #expect(r.bolag[0].ordlista == "två")
        // Utan ordlista behålls den sparade (provlägets stoppa utan ordlista).
        try r.anvand(namn: "BOLAGET AB", ordlista: nil, tid: Date(timeIntervalSince1970: 3))
        #expect(r.bolag[0].ordlista == "två")
        #expect(r.bolag[0].senastAnvand == Date(timeIntervalSince1970: 3))
        // En tom sträng tömmer den.
        try r.anvand(namn: "Bolaget AB", ordlista: "", tid: Date(timeIntervalSince1970: 4))
        #expect(r.bolag[0].ordlista == "")
        #expect(r.hitta("") == nil)
    }

    @Test func trasigFilDopsOm() throws {
        let t = try TillfalligMapp()
        let fil = t.url.appendingPathComponent("ordlistor.json")
        try Data("{ inte json".utf8).write(to: fil)
        let r = Bolagsregister(fil: fil)
        #expect(r.bolag.isEmpty)
        let trasig = try #require(r.trasigFil)
        #expect(trasig.lastPathComponent.hasPrefix("ordlistor-trasig-"))
        #expect(FileManager.default.fileExists(atPath: trasig.path))
        #expect(!FileManager.default.fileExists(atPath: fil.path))
        try r.anvand(namn: "Nytt AB", ordlista: "x")
        #expect(Bolagsregister(fil: fil).bolag.count == 1)
    }

    @Test func taBortOchAndra() throws {
        let t = try TillfalligMapp()
        let fil = t.url.appendingPathComponent("ordlistor.json")
        let r = Bolagsregister(fil: fil)
        try r.anvand(namn: "Bolaget AB", ordlista: "ett", tid: Date(timeIntervalSince1970: 10))
        try r.anvand(namn: "Andra AB", ordlista: "två", tid: Date(timeIntervalSince1970: 20))
        try r.andraOrdlista(namn: "bolaget ab", till: "tre")
        #expect(r.hitta("Bolaget AB")?.ordlista == "tre")
        #expect(r.hitta("Bolaget AB")?.senastAnvand == Date(timeIntervalSince1970: 10))   // räknas inte som använt
        try r.taBort(namn: " BOLAGET AB")
        #expect(r.hitta("Bolaget AB") == nil)
        #expect(Bolagsregister(fil: fil).namnSenastForst == ["Andra AB"])
        let ny = try r.laggTill(namn: " Nytt AB ")
        #expect(ny?.namn == "Nytt AB" && ny?.ordlista == "")
        #expect(try r.laggTill(namn: "andra ab")?.ordlista == "två")   // finns redan: orört
        #expect(try r.laggTill(namn: "  ") == nil)
        #expect(Bolagsregister(fil: fil).bolag.count == 2)
    }
}
