import Foundation

/// Filen `upptagen` (9.2, 10.9): finns så länge en inspelning pågår eller kön inte är tom, och
/// innehåller appens process-id. `installera.sh` läser den före bytet av appen.
public struct Upptagenmarkering: Sendable {
    public let fil: URL

    public init(fil: URL) { self.fil = fil }

    /// Platsen utanför provläge; i provläge ligger filen under `--rot`.
    public static var standardfil: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TScribe/upptagen")
    }

    /// Skriver eller tar bort filen så att den stämmer med `upptagen`.
    public func satt(_ upptagen: Bool, pid: Int32 = ProcessInfo.processInfo.processIdentifier) {
        if upptagen {
            try? FileManager.default.createDirectory(at: fil.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? "\(pid)\n".write(to: fil, atomically: true, encoding: .utf8)
        } else {
            try? FileManager.default.removeItem(at: fil)
        }
    }

    /// Sant om filen finns och dess process-id lever. En kvarglömd fil från en kraschad app räknas som ledig.
    public var arUpptagen: Bool {
        guard let s = try? String(contentsOf: fil, encoding: .utf8),
              let pid = Int32(s.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }
}
