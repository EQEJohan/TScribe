import Foundation
import TScribeKarna

/// Provläget (14.3): startargumentet --provlage slår på det, --rot <mapp> säger var allt skrivs.
/// URL-kommandon lyds bara i provläge; tillståndet skrivs till <rot>/tillstand.json efter varje övergång.
struct Provlage {
    let rot: URL

    /// Läser startargumenten. Utan --provlage: nil.
    static func franArgument(_ a: [String] = CommandLine.arguments) -> Provlage? {
        guard a.contains("--provlage") else { return nil }
        guard let i = a.firstIndex(of: "--rot"), i + 1 < a.count else {
            Logg.skriv("--provlage utan --rot; provläget slås inte på")
            return nil
        }
        return Provlage(rot: URL(fileURLWithPath: a[i + 1], isDirectory: true))
    }

    var transkriberingar: URL { rot.appendingPathComponent("Transkriberingar", isDirectory: true) }
    var tillstandsfil: URL { rot.appendingPathComponent("tillstand.json") }

    struct Kopost: Encodable { let mapp: String; let steg: String }

    /// Fältet `app` (steg 18).
    struct Appfalt: Encodable {
        let commit: String?
        let tillganglig: String?
        let steg: String?
        func encode(to e: Encoder) throws {
            var c = e.container(keyedBy: N.self)
            try c.encode(commit, forKey: .commit); try c.encode(tillganglig, forKey: .tillganglig); try c.encode(steg, forKey: .steg)
        }
        enum N: String, CodingKey { case commit, tillganglig, steg }
    }

    /// Fältet `whisper` (steg 19).
    struct Whisperfalt: Encodable {
        let installerad: String?
        let tillganglig: String?
        let steg: String?
        let kontroll: String?
        func encode(to e: Encoder) throws {
            var c = e.container(keyedBy: N.self)
            try c.encode(installerad, forKey: .installerad); try c.encode(tillganglig, forKey: .tillganglig)
            try c.encode(steg, forKey: .steg); try c.encode(kontroll, forKey: .kontroll)
        }
        enum N: String, CodingKey { case installerad, tillganglig, steg, kontroll }
    }

    struct Tillstand: Encodable {
        var tillstand: String
        var mapp: String?
        var fel: String?
        var senastKlar: String?
        var avbrutna: [String] = []
        var tyst = false
        var ko: [Kopost] = []
        var klara: [String] = []
        var app: Appfalt?
        var whisper: Whisperfalt?

        func encode(to e: Encoder) throws {
            var c = e.container(keyedBy: Nyckel.self)
            try c.encode(tillstand, forKey: .tillstand)
            try c.encode(mapp, forKey: .mapp)          // null skrivs ut, inte utelämnas
            try c.encode(fel, forKey: .fel)
            try c.encode(senastKlar, forKey: .senastKlar)
            try c.encode(avbrutna, forKey: .avbrutna)
            try c.encode(tyst, forKey: .tyst)
            try c.encode(ko, forKey: .ko)
            try c.encode(klara, forKey: .klara)
            try c.encode(app, forKey: .app)
            try c.encode(whisper, forKey: .whisper)
        }
        enum Nyckel: String, CodingKey { case tillstand, mapp, fel, senastKlar, avbrutna, tyst, ko, klara, app, whisper }
    }

    func skriv(_ t: Tillstand) {
        let kodare = JSONEncoder()
        kodare.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? kodare.encode(t) else { return }
        try? FileManager.default.createDirectory(at: rot, withIntermediateDirectories: true)
        try? data.write(to: tillstandsfil, options: .atomic)
    }

    /// Ett URL-kommando: `tscribe://<kommando>?nyckel=värde…`.
    struct Kommando {
        let namn: String
        let parametrar: [String: String]

        init?(_ url: URL) {
            guard url.scheme == "tscribe", let host = url.host else { return nil }
            namn = host
            var p: [String: String] = [:]
            for q in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
                p[q.name] = q.value ?? ""
            }
            parametrar = p
        }
    }
}
