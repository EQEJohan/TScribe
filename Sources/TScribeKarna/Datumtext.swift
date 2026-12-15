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
}
