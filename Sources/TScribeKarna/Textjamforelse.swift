import Foundation

/// Jämförelse av text mot facit (14.1): gemener, skiljetecken bort, blanktecken hopslagna, därefter
/// andelen felaktiga ord (insatta, strukna och utbytta ord delat med antalet ord i facit).
public enum Textjamforelse {
    public static func ord(_ text: String) -> [String] {
        let gemener = text.lowercased()
        let rensad = String(gemener.unicodeScalars.map { CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0) ? Character($0) : " " })
        return rensad.split(whereSeparator: { $0 == " " }).map(String.init)
    }

    public static func felandel(facit: String, text: String) -> Double {
        let f = ord(facit), t = ord(text)
        guard !f.isEmpty else { return t.isEmpty ? 0 : 1 }
        return Double(avstand(f, t)) / Double(f.count)
    }

    /// Levenshteinavståndet räknat i ord.
    static func avstand(_ a: [String], _ b: [String]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var fore = Array(0...b.count)
        var nu = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            nu[0] = i
            for j in 1...b.count {
                nu[j] = min(fore[j] + 1, nu[j - 1] + 1, fore[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            swap(&fore, &nu)
        }
        return fore[b.count]
    }
}
