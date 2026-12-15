import Foundation
import Testing
@testable import TScribeKarna

/// Argumenten når programmet med samma byte som strängen; å, ä och ö delas inte upp (Avvikelser, steg 11).
@Suite struct ProgramstartTest {
    @Test func argumentenOforandrade() async throws {
        let text = "Namn och termer: Åkesson, Sjöberg, Hägglund."
        let fel = Pipe()
        let p = try Programstart.starta(URL(fileURLWithPath: "/bin/sh"), argument: ["-c", "printf %s \"$0\" >&2; exit 3", text],
                                        stderr: fel.fileHandleForWriting)
        try fel.fileHandleForWriting.close()
        let kod = await p.vanta()
        let ut = try fel.fileHandleForReading.readToEnd() ?? Data()
        #expect(kod == 3)
        #expect(ut == Data(text.utf8))
    }

    @Test func avslutasMedSignal() async throws {
        let p = try Programstart.starta(URL(fileURLWithPath: "/bin/sleep"), argument: ["30"], stderr: FileHandle.standardError)
        p.avsluta()
        #expect(await p.vanta() == 128 + SIGTERM)
    }
}
