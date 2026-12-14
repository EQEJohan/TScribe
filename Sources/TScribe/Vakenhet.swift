import Foundation
import TScribeKarna

/// Håller Macen vaken (avsnitt 4) så länge något pågår. Hindrar också App Nap.
/// Skärmen får slockna. Ett stängt lock söver Macen ändå.
final class Vakenhet {
    private var aktivitet: NSObjectProtocol?

    var aktiv: Bool { aktivitet != nil }

    func borja() {
        guard aktivitet == nil else { return }
        aktivitet = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "TScribe spelar in")
        Logg.skriv("Vakenhet: på")
    }

    func slappa() {
        guard let aktivitet else { return }
        ProcessInfo.processInfo.endActivity(aktivitet)
        self.aktivitet = nil
        Logg.skriv("Vakenhet: av")
    }
}
