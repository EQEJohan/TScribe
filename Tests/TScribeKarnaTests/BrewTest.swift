import Foundation
import Testing
@testable import TScribeKarna

/// Svaren från Homebrew; formen är den verkliga från Homebrew 2026-12 (Avvikelser, steg 19).
@Suite struct BrewTest {
    static let nyare = """
    {
      "formulae": [
        {
          "name": "whisper.cpp",
          "installed_versions": ["1.9.6"],
          "current_version": "1.9.7",
          "pinned": false,
          "pinned_version": null
        }
      ],
      "casks": []
    }
    """
    static let tom = "{\n  \"formulae\": [],\n  \"casks\": []\n}\n"

    @Test func nyareVersionFinns() throws {
        #expect(try Brew.tolkaOutdated(json: Self.nyare) == Brew.Outdated(tillganglig: "1.9.7", installerad: "1.9.6", last: false))
    }

    @Test func tomListaOchLast() throws {
        #expect(try Brew.tolkaOutdated(json: Self.tom) == Brew.Outdated(tillganglig: nil, installerad: nil, last: false))
        let last = Self.nyare.replacingOccurrences(of: "\"pinned\": false", with: "\"pinned\": true")
        #expect(try Brew.tolkaOutdated(json: last).last)
    }

    /// Utan nätverk: avslutskod 0 och tom lista, men `Error:` på stderr (utfall i steg 19).
    @Test func natverkNereOchSkrap() {
        #expect(throws: Brew.Fel.natverk) {
            try Brew.tolkaOutdated(json: Self.tom, stderr: "==> Auto-updating Homebrew...\nError: Failed to download https://formulae.brew.sh/api/internal/packages.arm64_tahoe.jws.json!\n")
        }
        #expect(throws: Brew.Fel.otolkbart) { try Brew.tolkaOutdated(json: "<html>inte json") }
        #expect(throws: Brew.Fel.otolkbart) { try Brew.tolkaOutdated(json: "{\"casks\": []}") }
    }

    @Test func listaVersioner() {
        #expect(Brew.tolkaVersioner("whisper.cpp 1.9.6\n") == "1.9.6")
        #expect(Brew.tolkaVersioner("whisper.cpp 1.9.6 1.10.0") == "1.10.0")
        #expect(Brew.tolkaVersioner("whisper-cpp 1.8.2") == "1.8.2")
        #expect(Brew.tolkaVersioner("") == nil)
        #expect(Brew.tolkaVersioner("Error: No such keg") == nil)
    }

    @Test func sokvagar() {
        #expect(Brew.whisperCli(brew: "/opt/homebrew/bin/brew").path == "/opt/homebrew/bin/whisper-cli")
        #expect(Brew.cellarCli(brew: "/opt/homebrew/bin/brew", version: "1.9.6").path
                == "/opt/homebrew/Cellar/whisper.cpp/1.9.6/bin/whisper-cli")
    }
}
