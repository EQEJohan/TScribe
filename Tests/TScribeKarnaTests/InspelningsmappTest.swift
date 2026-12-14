import Foundation
import Testing
@testable import TScribeKarna

@Suite struct InspelningsmappTest {
    typealias I = Inspelningsmapp

    @Test func lagenUtifranFiler() throws {
        let t = try TillfalligMapp()
        #expect(I.lage(try t.mapp("tom")) == .tom)
        #expect(I.lage(try t.mapp("krasch", filer: [I.inspelning])) == .avbruten)
        #expect(I.lage(try t.mapp("stoppad", filer: [I.ljud])) == .avbruten)
        #expect(I.lage(try t.mapp("halv", filer: [I.ljud, I.ljud16k])) == .avbruten)
        #expect(I.lage(try t.mapp("klar", filer: [I.ljud, I.transkriptText, I.transkriptSrt])) == .klar)
        // Ompackningen misslyckades men transkriberingen gick (avsnitt 11): .mov finns kvar, men den är klar
        // först när .mov är borta – annars räknas den som avbruten och tas upp från menyn.
        #expect(I.lage(try t.mapp("movochtext", filer: [I.inspelning, I.transkriptText])) == .avbruten)
    }

    @Test func aktivMappArPagaende() throws {
        let t = try TillfalligMapp()
        let m = try t.mapp("nu", filer: [I.inspelning])
        #expect(I.lage(m, aktiva: [m]) == .pagaende)
    }

    @Test func avbrutnaListasNyastForst() throws {
        let t = try TillfalligMapp()
        let a = try t.mapp("a", filer: [I.inspelning])
        let b = try t.mapp("b", filer: [I.ljud])
        try t.mapp("c", filer: [I.ljud, I.transkriptText])
        try t.mapp("d")
        let gammal = Date(timeIntervalSinceNow: -3600)
        try FileManager.default.setAttributes([.creationDate: gammal], ofItemAtPath: a.path)
        let lista = I.avbrutna(i: t.url).map(\.lastPathComponent)
        #expect(lista == ["b", "a"])
        #expect(I.avbrutna(i: t.url, aktiva: [b]).map(\.lastPathComponent) == ["a"])
    }

    @Test func rotSomSaknasGerTomLista() {
        let saknas = URL(fileURLWithPath: "/finns/inte/\(UUID().uuidString)")
        #expect(I.avbrutna(i: saknas).isEmpty)
    }
}
