import Foundation

/// Datum som i menyn och i statusraderna: `14 dec 14.32` (7.2, 9.4).
public enum Datumtext {
    static let manader = ["jan", "feb", "mar", "apr", "maj", "jun", "jul", "aug", "sep", "okt", "nov", "dec"]

    public static func kort(_ tid: Date, tidszon: TimeZone = .current) -> String {
        var k = Calendar(identifier: .gregorian)
        k.timeZone = tidszon
        let d = k.dateComponents([.day, .month, .hour, .minute], from: tid)
        return String(format: "%d %@ %02d.%02d", d.day!, manader[d.month! - 1], d.hour!, d.minute!)
    }

    /// Datum med år, för appens version: `12 dec 2026` (10.7).
    public static func medAr(_ tid: Date, tidszon: TimeZone = .current) -> String {
        var k = Calendar(identifier: .gregorian)
        k.timeZone = tidszon
        let d = k.dateComponents([.day, .month, .year], from: tid)
        return "\(d.day!) \(manader[d.month! - 1]) \(d.year!)"
    }

    /// Dag och månad: `14 dec`, för menyraden om en nyare version (10.8).
    public static func dag(_ tid: Date, tidszon: TimeZone = .current) -> String {
        var k = Calendar(identifier: .gregorian)
        k.timeZone = tidszon
        let d = k.dateComponents([.day, .month], from: tid)
        return "\(d.day!) \(manader[d.month! - 1])"
    }
}
