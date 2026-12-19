import Foundation

/// Gränserna för ledigt diskutrymme (avsnitt 11): rena beslut, så att de går att pröva utan en full disk.
public enum Diskutrymme {
    /// Minsta lediga utrymme för att en inspelning ska få starta.
    public static let forStart: Int64 = 1_000_000_000
    /// Under detta stoppas en pågående inspelning, medan filen ännu går att stänga.
    public static let underInspelning: Int64 = 200_000_000
    /// Hur ofta utrymmet kontrolleras under en inspelning, i sekunder.
    public static let kontrollintervall = 30

    public static func rackerForStart(ledigt: Int64) -> Bool { ledigt >= forStart }
    public static func masteStoppa(ledigt: Int64) -> Bool { ledigt < underInspelning }

    /// Ledigt utrymme för viktig användning på den volym där `url` ligger, eller nil om det inte går att läsa.
    public static func ledigt(vid url: URL) -> Int64? {
        var u = url
        while !FileManager.default.fileExists(atPath: u.path) && u.pathComponents.count > 1 { u.deleteLastPathComponent() }
        return (try? u.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }
}
