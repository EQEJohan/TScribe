import AppKit

/// Menyradens ikon (7.1).
enum Ikon {
    /// Vilar: SF-symbolen waveform som mallbild.
    static let vilar: NSImage = {
        let b = NSImage(systemSymbolName: "waveform", accessibilityDescription: "TScribe")!
        b.isTemplate = true
        return b
    }()

    /// Spelar in: waveform med en röd fylld prick nere till höger. Ingen mallbild, eftersom mallbilder
    /// blir enfärgade; vågformen ritas därför i menyradens textfärg när bilden ritas.
    static let spelarIn: NSImage = {
        let symbol = NSImage(systemSymbolName: "waveform", accessibilityDescription: "TScribe spelar in")!
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))!
        let storlek = NSSize(width: symbol.size.width + 3, height: max(symbol.size.height, 16))
        let bild = NSImage(size: storlek, flipped: false) { ram in
            let s = symbol.size
            let ruta = NSRect(x: 0, y: (ram.height - s.height) / 2, width: s.width, height: s.height)
            // Vågformen i textfärgen för den ljusa eller mörka menyraden.
            let tonad = NSImage(size: s, flipped: false) { r in
                symbol.draw(in: r)
                NSColor.labelColor.set()
                r.fill(using: .sourceAtop)
                return true
            }
            tonad.draw(in: ruta)
            let d: CGFloat = 7
            let prick = NSRect(x: ram.width - d, y: 0.5, width: d, height: d)
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: prick).fill()
            return true
        }
        bild.isTemplate = false
        return bild
    }()
}
