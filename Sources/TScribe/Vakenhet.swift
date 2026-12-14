import Foundation
import TScribeKarna

/// Håller Macen vaken (avsnitt 4) så länge något pågår. Hindrar också App Nap.
///
/// Under inspelning hålls dessutom skärmen tänd: när skärmen slocknar stoppar ScreenCaptureKit
/// strömmen med felet "Failed to find any displays or windows to capture" (utfall i steg 8, se Avvikelser).
/// Under transkribering utan inspelning får skärmen slockna. Ett stängt lock söver Macen ändå.
final class Vakenhet {
    private var aktivitet: NSObjectProtocol?
    private var skarm: NSObjectProtocol?

    var aktiv: Bool { aktivitet != nil }

    /// Macen vaken, utan att röra skärmen.
    func borja() {
        guard aktivitet == nil else { return }
        aktivitet = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "TScribe spelar in")
        Logg.skriv("Vakenhet: på")
    }

    /// Skärmen tänd, så länge en inspelning pågår.
    func hallSkarmenTand(_ pa: Bool) {
        if pa, skarm == nil {
            skarm = ProcessInfo.processInfo.beginActivity(
                options: [.idleDisplaySleepDisabled],
                reason: "TScribe spelar in – skärmen hålls tänd")
            Logg.skriv("Skärmen hålls tänd")
        } else if !pa, let s = skarm {
            ProcessInfo.processInfo.endActivity(s)
            skarm = nil
            Logg.skriv("Skärmen får slockna")
        }
    }

    func slappa() {
        hallSkarmenTand(false)
        guard let aktivitet else { return }
        ProcessInfo.processInfo.endActivity(aktivitet)
        self.aktivitet = nil
        Logg.skriv("Vakenhet: av")
    }
}
