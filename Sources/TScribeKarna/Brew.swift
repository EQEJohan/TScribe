import Foundation

/// Svaren från Homebrew i 6.7, tolkade som rena funktioner (BrewTest). Formeln heter `whisper.cpp`
/// sedan Homebrew döpte om den; det gamla namnet `whisper-cpp` fungerar fortfarande som alias.
public enum Brew {
    public static let formel = "whisper.cpp"
    public static let standardsokvag = "/opt/homebrew/bin/brew"

    public struct Outdated: Sendable, Equatable {
        public var tillganglig: String?
        public var installerad: String?
        public var last: Bool
    }

    public enum Fel: Error, Equatable { case otolkbart, natverk }

    /// `brew outdated --json=v2 --formula whisper.cpp`. Tom lista: inget nyare. Utan nätverk svarar
    /// Homebrew ändå med avslutskod 0 och en tom lista, men skriver `Error:` på stderr; det räknas som
    /// en misslyckad kontroll, så att ett gammalt svar inte tas för ett nytt.
    public static func tolkaOutdated(json: String, stderr: String = "") throws -> Outdated {
        if stderr.contains("Error:") { throw Fel.natverk }
        guard let data = json.data(using: .utf8),
              let rot = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let formler = rot["formulae"] as? [[String: Any]] else { throw Fel.otolkbart }
        guard let f = formler.first(where: { ["whisper.cpp", "whisper-cpp"].contains($0["name"] as? String) }) else {
            return Outdated(tillganglig: nil, installerad: nil, last: false)
        }
        guard let ny = f["current_version"] as? String else { throw Fel.otolkbart }
        let installerade = f["installed_versions"] as? [String] ?? []
        return Outdated(tillganglig: ny, installerad: installerade.max(by: jamfor),
                        last: (f["pinned"] as? Bool) ?? false)
    }

    /// `brew list --versions whisper.cpp`: `whisper.cpp 1.8.2`, eller flera versioner på raden; den
    /// högsta räknas. Tom rad: inte installerat.
    public static func tolkaVersioner(_ rad: String) -> String? {
        let delar = rad.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        guard delar.count >= 2, ["whisper.cpp", "whisper-cpp"].contains(delar[0]) else { return nil }
        return delar.dropFirst().max(by: jamfor)
    }

    /// Versionsnummer jämförda tal för tal: 1.10.0 är större än 1.9.6.
    public static func jamfor(_ a: String, _ b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        let y = b.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p < q }
        }
        return false
    }

    /// Prefixet för en `brew` på `<prefix>/bin/brew`: där ligger `bin/whisper-cli` och `Cellar/`.
    public static func prefix(brew: String) -> URL {
        URL(fileURLWithPath: brew).deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Den installerade, länkade `whisper-cli`.
    public static func whisperCli(brew: String) -> URL { prefix(brew: brew).appendingPathComponent("bin/whisper-cli") }

    /// En viss versions `whisper-cli` i Cellar (6.7): reservversionen.
    public static func cellarCli(brew: String, version: String) -> URL {
        prefix(brew: brew).appendingPathComponent("Cellar/\(formel)/\(version)/bin/whisper-cli")
    }
}
