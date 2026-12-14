import Foundation

/// Namn på inspelningarnas mappar (avsnitt 9.1).
///
/// - En mapp skapas när inspelningen startar och heter då `ÅÅÅÅ-MM-DD_TT.MM`.
/// - Får inspelningen ett namn döps den om till `ÅÅÅÅ-MM-DD_<namn>`.
/// - Namnet rensas: `/` och `:` blir `-`, blanktecken i början och slutet tas bort, högst 80 tecken.
/// - Finns mappen redan läggs ` 2`, ` 3` och så vidare till.
public enum Mappnamn {
    public static let maxLangd = 80

    /// `ÅÅÅÅ-MM-DD_TT.MM` för starttiden.
    public static func startnamn(_ tid: Date, tidszon: TimeZone = .current) -> String {
        "\(datum(tid, tidszon: tidszon))_\(klockslag(tid, tidszon: tidszon))"
    }

    /// Mappens namn för en inspelning som startade vid `start` och fick namnet `namn`.
    /// Ett tomt namn, eller ett som blir tomt efter rensning, ger klockslaget.
    public static func namn(start: Date, namn: String?, tidszon: TimeZone = .current) -> String {
        let rent = rensa(namn ?? "")
        if rent.isEmpty { return startnamn(start, tidszon: tidszon) }
        return "\(datum(start, tidszon: tidszon))_\(rent)"
    }

    /// Byter `/` och `:` mot `-`, tar bort blanktecken i början och slutet och kortar till 80 tecken.
    public static func rensa(_ namn: String) -> String {
        var s = namn.replacingOccurrences(of: "/", with: "-")
                    .replacingOccurrences(of: ":", with: "-")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count > maxLangd {
            s = String(s.prefix(maxLangd)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }

    /// Ett namn som inte finns i `mapp`: `bas`, annars `bas 2`, `bas 3` …
    /// `utom` är en mapp som får heta så (den som döps om), och räknas inte som krock.
    public static func ledigt(_ bas: String, i mapp: URL, utom: URL? = nil,
                              filhanterare: FileManager = .default) -> String {
        func upptaget(_ namn: String) -> Bool {
            let url = mapp.appendingPathComponent(namn, isDirectory: true)
            if let utom, url.standardizedFileURL.path == utom.standardizedFileURL.path { return false }
            return filhanterare.fileExists(atPath: url.path)
        }
        if !upptaget(bas) { return bas }
        var n = 2
        while upptaget("\(bas) \(n)") { n += 1 }
        return "\(bas) \(n)"
    }

    private static func datum(_ tid: Date, tidszon: TimeZone) -> String {
        let k = kalender(tidszon).dateComponents([.year, .month, .day], from: tid)
        return String(format: "%04d-%02d-%02d", k.year!, k.month!, k.day!)
    }

    private static func klockslag(_ tid: Date, tidszon: TimeZone) -> String {
        let k = kalender(tidszon).dateComponents([.hour, .minute], from: tid)
        return String(format: "%02d.%02d", k.hour!, k.minute!)
    }

    private static func kalender(_ tidszon: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = tidszon
        return c
    }
}
