import Foundation
import Testing
@testable import TScribeKarna

/// `installera.sh` och startraden (10.6, 14.2).
@Suite struct InstallationTest {
    static let kod = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// Kör ett program och ger avslutskoden och utskriften.
    static func kor(_ program: String, _ argument: [String], stdin: String? = nil) throws -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: program)
        p.arguments = argument
        p.currentDirectoryURL = kod
        let ut = Pipe()
        p.standardOutput = ut
        p.standardError = ut
        let in_ = Pipe()
        p.standardInput = in_
        try p.run()
        if let stdin { in_.fileHandleForWriting.write(Data(stdin.utf8)) }
        try? in_.fileHandleForWriting.close()
        let data = ut.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    static func startrad(i text: String) -> String? {
        text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("/bin/bash -c 'set -e;") }
    }

    @Test func skriptetOchStartradenArGiltigBash() throws {
        #expect(try Self.kor("/bin/bash", ["-n", "skript/installera.sh"]).0 == 0)
        let design = try String(contentsOf: Self.kod.appendingPathComponent("docs/design.md"), encoding: .utf8)
        let rad = try #require(Self.startrad(i: design))
        #expect(try Self.kor("/bin/bash", ["-n"], stdin: rad + "\n").0 == 0)
    }

    @Test func startradenIReadmeArTeckenlik() throws {
        let design = try String(contentsOf: Self.kod.appendingPathComponent("docs/design.md"), encoding: .utf8)
        let readme = try String(contentsOf: Self.kod.appendingPathComponent("README.md"), encoding: .utf8)
        let a = try #require(Self.startrad(i: design))
        let b = try #require(Self.startrad(i: readme))
        #expect(a == b)
    }

    @Test func torrkorningGerEnRadPerPunkt() throws {
        let (kod, ut) = try Self.kor("/bin/bash", ["skript/installera.sh", "--torrkorning"])
        #expect(kod == 0, "\(ut)")
        let rader = ut.split(separator: "\n")
        #expect(rader.count == 10, "\(ut)")
        for (i, r) in rader.enumerated() {
            #expect(r.hasPrefix("\(i + 1) "), "\(r)")
            #expect(r.hasSuffix(": finns") || r.hasSuffix(": skulle göras"), "\(r)")
        }
    }
}
