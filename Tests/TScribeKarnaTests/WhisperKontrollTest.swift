import Foundation
import Testing
@testable import TScribeKarna

@Suite struct WhisperKontrollTest {
    static let hjalp = try! String(contentsOf: Hjalpskript.mapp.appendingPathComponent("whisper-hjalp.txt"), encoding: .utf8)

    @Test func hjalptexten() {
        #expect(WhisperKontroll.tolkaHjalp(Self.hjalp, avslutskod: 0) == .godkand)
        let utanCarry = Self.hjalp.split(separator: "\n").filter { !$0.contains("--carry-initial-prompt") }.joined(separator: "\n")
        #expect(WhisperKontroll.tolkaHjalp(utanCarry, avslutskod: 0) == .utanCarry)
        let utanSrt = Self.hjalp.split(separator: "\n").filter { !$0.contains("--output-srt") }.joined(separator: "\n")
        #expect(WhisperKontroll.tolkaHjalp(utanSrt, avslutskod: 0) == .underkand(saknas: ["--output-srt"]))
        #expect(WhisperKontroll.tolkaHjalp("error: unknown argument: --help\n" + Self.hjalp, avslutskod: 0) == .underkand(saknas: []))
        #expect(WhisperKontroll.tolkaHjalp(Self.hjalp, avslutskod: 1) == .underkand(saknas: []))
    }

    @Test func tabellenOverUtfall() {
        typealias K = WhisperKontroll
        #expect(K.utfall(hjalp: .godkand, korning: true, gammalGodkand: nil) == .godkand)
        #expect(K.utfall(hjalp: .utanCarry, korning: true, gammalGodkand: nil) == .godkandUtanCarry)
        #expect(K.utfall(hjalp: .godkand, korning: false, gammalGodkand: true) == .reserv)
        #expect(K.utfall(hjalp: .underkand(saknas: ["--output-srt"]), korning: false, gammalGodkand: true) == .reserv)
        #expect(K.utfall(hjalp: .underkand(saknas: []), korning: false, gammalGodkand: false) == .underkand)
        #expect(K.utfall(hjalp: .godkand, korning: false, gammalGodkand: nil) == .underkand)
    }

    @Test func korningen() throws {
        let t = try TillfalligMapp()
        let txt = t.url.appendingPathComponent("t.txt"), srt = t.url.appendingPathComponent("t.srt")
        #expect(!WhisperKontroll.korningGodkand(avslutskod: 0, stderr: "", txt: txt, srt: srt))
        try "Detta är ett prov.".write(to: txt, atomically: true, encoding: .utf8)
        try "1".write(to: srt, atomically: true, encoding: .utf8)
        #expect(WhisperKontroll.korningGodkand(avslutskod: 0, stderr: "", txt: txt, srt: srt))
        #expect(!WhisperKontroll.korningGodkand(avslutskod: 0, stderr: "error: unknown argument: -mc", txt: txt, srt: srt))
        #expect(!WhisperKontroll.korningGodkand(avslutskod: 1, stderr: "", txt: txt, srt: srt))
        try " \n".write(to: txt, atomically: true, encoding: .utf8)
        #expect(!WhisperKontroll.korningGodkand(avslutskod: 0, stderr: "", txt: txt, srt: srt))
    }
}
