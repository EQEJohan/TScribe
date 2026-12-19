import Foundation
import Testing
@testable import TScribeKarna

@Suite struct UpptagenmarkeringTest {
    @Test func skrivsOchTasBort() throws {
        let t = try TillfalligMapp(); let mapp = t.url
        let m = Upptagenmarkering(fil: mapp.appendingPathComponent("under/upptagen"))
        #expect(!m.arUpptagen)
        m.satt(true)
        #expect(FileManager.default.fileExists(atPath: m.fil.path))
        #expect(try String(contentsOf: m.fil, encoding: .utf8) == "\(ProcessInfo.processInfo.processIdentifier)\n")
        #expect(m.arUpptagen)
        m.satt(false)
        #expect(!FileManager.default.fileExists(atPath: m.fil.path))
        #expect(!m.arUpptagen)
    }

    /// En fil kvar från en app som inte lever räknas som ledig.
    @Test func dodProcessArLedig() throws {
        let t = try TillfalligMapp(); let mapp = t.url
        let m = Upptagenmarkering(fil: mapp.appendingPathComponent("upptagen"))
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try p.run(); p.waitUntilExit()
        m.satt(true, pid: p.processIdentifier)
        #expect(!m.arUpptagen)
        try "skräp\n".write(to: m.fil, atomically: true, encoding: .utf8)
        #expect(!m.arUpptagen)
    }
}
