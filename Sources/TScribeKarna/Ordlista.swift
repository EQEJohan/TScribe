import Foundation

/// Ordlistan och prompten till modellen (6.4).
public enum Ordlista {
    /// Högst så många tecken per ordlista (6.4; utfall i steg 11).
    public static let maxTecken = 500

    /// Blanktecken i början och slutet bort, radbrytningar blir mellanslag, högst `maxTecken` tecken.
    public static func rensa(_ text: String) -> String {
        let enRad = text.components(separatedBy: .newlines).joined(separator: " ")
        return String(enRad.trimmingCharacters(in: .whitespaces).prefix(maxTecken))
    }

    /// `Namn och termer: <ordlistan>.`, eller nil när ordlistan är tom. En avslutande punkt eller ett
    /// avslutande komma i ordlistan tas bort, så att prompten slutar med en enda punkt.
    public static func prompt(_ ordlista: String?) -> String? {
        var o = rensa(ordlista ?? "")
        while let s = o.last, s == "." || s == "," || s == ";" || s == " " { o.removeLast() }
        return o.isEmpty ? nil : "Namn och termer: \(o)."
    }

    /// whisper-cli varnar när prompten är längre än modellen tar emot; då föll ordlistans början bort.
    public static func kortades(whisperlogg: String) -> Bool {
        whisperlogg.contains("initial prompt is too long")
    }
}
