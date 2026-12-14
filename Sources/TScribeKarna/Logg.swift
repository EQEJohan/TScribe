import Foundation

/// Appens egen logg, ~/Library/Logs/TScribe/tscribe.log (9.2).
public enum Logg {
    public static let mapp = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/TScribe", isDirectory: true)
    public static var fil: URL { mapp.appendingPathComponent("tscribe.log") }
    private static let ko = DispatchQueue(label: "se.eqe.tscribe.logg")

    public static func skriv(_ rad: String) {
        let tid = ISO8601DateFormatter.string(from: Date(), timeZone: .current,
                                              formatOptions: [.withInternetDateTime, .withFractionalSeconds])
        let text = "\(tid) \(rad)\n"
        ko.async {
            try? FileManager.default.createDirectory(at: mapp, withIntermediateDirectories: true)
            if let h = try? FileHandle(forWritingTo: fil) {
                h.seekToEndOfFile(); h.write(Data(text.utf8)); try? h.close()
            } else {
                try? Data(text.utf8).write(to: fil)
            }
        }
    }
}
