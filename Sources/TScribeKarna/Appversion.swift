import Foundation

/// Stämplarna som `bygg.sh` skriver i den byggda appens Info.plist (10.7).
public struct Appversion: Sendable, Equatable {
    public var kodmapp: String?
    public var commit: String?
    public var datum: Date?
    public var egnaAndringar: Bool

    public init(kodmapp: String?, commit: String?, datum: Date?, egnaAndringar: Bool) {
        self.kodmapp = kodmapp; self.commit = commit; self.datum = datum; self.egnaAndringar = egnaAndringar
    }

    /// Läser stämplarna ur en Info.plist-ordbok.
    public init(info: [String: Any]) {
        kodmapp = info["TScribeKodmapp"] as? String
        commit = info["TScribeCommit"] as? String
        datum = (info["TScribeCommitDatum"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        let e = info["TScribeEgnaAndringar"]
        egnaAndringar = (e as? Bool) ?? ((e as? String).map { $0 == "true" || $0 == "1" || $0 == "YES" } ?? false)
    }

    public static var installerad: Appversion { Appversion(info: Bundle.main.infoDictionary ?? [:]) }

    /// `version från 12 dec 2026 (a1b2c3d)`, eller `okänd version` om appen inte är byggd med stämplar.
    public func text(tidszon: TimeZone = .current) -> String {
        guard let commit, let datum else { return "okänd version" }
        return "version från \(Datumtext.medAr(datum, tidszon: tidszon)) (\(commit.prefix(7)))"
    }

    /// Statusrad 6 i inställningsfönstret (9.4); kontrollen mot kodförrådet kommer i steg 18.
    public func statusrad(tidszon: TimeZone = .current) -> String {
        var s = "TScribe – \(text(tidszon: tidszon))."
        if egnaAndringar { s += " Byggd från en kodmapp med egna ändringar – uppdateras för hand." }
        return s
    }
}

/// Kontrollen i 10.8: har kodförrådet en nyare version än den appen är byggd från? `git` i kodmappen
/// frågar, med den inloggning som `gh` eller nyckelringen har ställt in; appen har ingen egen hemlighet.
public enum Appkontroll: Sendable, Equatable {
    case ingenNy
    case ny(commit: String, datum: Date)
    /// `inloggning`, `kodmappSaknas` eller `annat` (värdet för `appKontrollFel`, 9.3).
    case fel(String)

    public static func kontrollera(kodmapp: URL, commit: String, tidsgrans: TimeInterval = 60,
                                   git: String = "/usr/bin/git") async -> Appkontroll {
        guard FileManager.default.fileExists(atPath: kodmapp.appendingPathComponent(".git").path) else { return .fel("kodmappSaknas") }
        let slut = Date().addingTimeInterval(tidsgrans)
        func kor(_ a: [String]) async -> Korning {
            await Korning.kor(git, ["-C", kodmapp.path] + a, tidsgrans: max(1, slut.timeIntervalSinceNow))
        }
        let hamta = await kor(["fetch", "--quiet", "origin", "main"])
        guard hamta.status == 0 else { return .fel(tolkaFel(hamta.fel)) }
        let antal = await kor(["rev-list", "--count", "\(commit)..origin/main"])
        guard antal.status == 0, let n = Int(antal.ut.trimmingCharacters(in: .whitespacesAndNewlines)) else { return .fel("annat") }
        if n == 0 { return .ingenNy }
        let logg = await kor(["log", "-1", "--format=%H%n%cI", "origin/main"])
        let rader = logg.ut.split(separator: "\n").map(String.init)
        guard logg.status == 0, rader.count >= 2, let d = ISO8601DateFormatter().date(from: rader[1]) else { return .fel("annat") }
        return .ny(commit: rader[0], datum: d)
    }

    /// Felutskriften från `git fetch` till ett av felen i 9.3. Att skilja inloggning från nätverk görs
    /// på texten (10.8); det som inte känns igen blir `annat`.
    public static func tolkaFel(_ stderr: String) -> String {
        let s = stderr.lowercased()
        let inloggning = ["could not read username", "authentication failed", "terminal prompts disabled",
                          "repository not found", "invalid username or password", "permission denied"]
        return inloggning.contains { s.contains($0) } ? "inloggning" : "annat"
    }
}

/// Ett program som körs till slut eller tills tidsgränsen, utan inmatning (stdin är /dev/null).
public struct Korning: Sendable {
    public var status: Int32
    public var ut: String
    public var fel: String

    public static func kor(_ program: String, _ argument: [String], miljo: [String: String] = [:],
                           tidsgrans: TimeInterval) async -> Korning {
        await withCheckedContinuation { fortsatt in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: program)
                p.arguments = argument
                var env = ProcessInfo.processInfo.environment
                env["GIT_TERMINAL_PROMPT"] = "0"
                env["PATH"] = "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
                env["HOMEBREW_NO_ENV_HINTS"] = "1"
                for (k, v) in miljo { env[k] = v }
                p.environment = env
                p.standardInput = FileHandle.nullDevice
                let ut = Pipe(), fel = Pipe()
                p.standardOutput = ut
                p.standardError = fel
                p.qualityOfService = .utility
                do { try p.run() } catch {
                    fortsatt.resume(returning: Korning(status: -1, ut: "", fel: "\(error)")); return
                }
                let tid = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + tidsgrans, execute: tid)
                // Båda rören läses samtidigt, så att ett fullt rör inte låser processen.
                var utData = Data(), felData = Data()
                let grupp = DispatchGroup()
                grupp.enter()
                DispatchQueue.global().async { utData = ut.fileHandleForReading.readDataToEndOfFile(); grupp.leave() }
                felData = fel.fileHandleForReading.readDataToEndOfFile()
                grupp.wait()
                p.waitUntilExit()
                tid.cancel()
                let status = p.terminationReason == .uncaughtSignal ? 128 + p.terminationStatus : p.terminationStatus
                fortsatt.resume(returning: Korning(status: status, ut: String(decoding: utData, as: UTF8.self),
                                                   fel: String(decoding: felData, as: UTF8.self)))
            }
        }
    }
}
