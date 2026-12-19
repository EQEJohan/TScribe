import Foundation

/// Anropet till whisper-cli (6.3): argumentlistan och tolkningen av förloppsraderna.
/// Argumenten skickas som en lista till Process; inget skal är inblandat.
public struct WhisperAnrop: Sendable, Equatable {
    public var program: URL
    public var modell: URL
    public var ljud: URL
    /// `sv` eller `en`. Anges alltid; standard i whisper-cli är `en`.
    public var sprak: String
    /// Utfilens sökväg utan ändelse; ger `<utan>.txt` och `<utan>.srt`.
    public var utfil: URL
    /// Prompten, `Namn och termer: <ordlistan>.`, eller nil (6.4).
    public var prompt: String?
    /// Om `--carry-initial-prompt` ska skickas med prompten (6.3, 6.7).
    public var bararPrompt = true
    public var tradar = 6
    public var straltbredd = 5
    public var basta = 5

    public init(program: URL, modell: URL, ljud: URL, sprak: String, utfil: URL, prompt: String? = nil) {
        self.program = program; self.modell = modell; self.ljud = ljud
        self.sprak = sprak; self.utfil = utfil; self.prompt = prompt
    }

    public var argument: [String] {
        var a = ["-m", modell.path, "-f", ljud.path, "-l", sprak,
                 "-t", String(tradar), "-bs", String(straltbredd), "-bo", String(basta),
                 "-otxt", "-osrt", "-of", utfil.path, "-pp",
                 "-mc", String(WhisperAnrop.kontexttak(prompt))]
        if let prompt, !prompt.isEmpty {
            a += ["--prompt", prompt]
            if bararPrompt { a.append("--carry-initial-prompt") }
        }
        return a
    }

    /// Taket för whispers textsammanhang (`-mc`), räknat i token och med prompten inräknad.
    /// Whisper för annars vidare den text den nyss skrivit och kan fastna i en upprepning
    /// resten av en lång inspelning (Avvikelser, steg 14). Utan prompt blir taket 0; med
    /// prompt räcker det till prompten men nästan inget mer. Svenska ordlistor ger ungefär
    /// 2,3 tecken per token; 1,8 ger marginal. 224 är modellens eget tak för prompten.
    public static func kontexttak(_ prompt: String?) -> Int {
        guard let prompt, !prompt.isEmpty else { return 0 }
        return min(224, Int((Double(prompt.count) / 1.8).rounded(.up)) + 1)
    }

    public var textfil: URL { utfil.appendingPathExtension("txt") }
    public var srtfil: URL { utfil.appendingPathExtension("srt") }

    /// Procenttalet ur en rad som `whisper_print_progress_callback: progress =  42%`, annars nil.
    public static func forlopp(_ rad: String) -> Int? {
        guard let r = rad.range(of: "progress =") else { return nil }
        let rest = rad[r.upperBound...].trimmingCharacters(in: .whitespaces)
        guard let procent = rest.firstIndex(of: "%") else { return nil }
        guard let tal = Int(rest[..<procent].trimmingCharacters(in: .whitespaces)), (0...100).contains(tal) else { return nil }
        return tal
    }

    /// Var whisper-cli finns (6.1): inställningarna whisperSokvag och whisperReserv, sedan de fasta platserna.
    public static func hittaProgram(installningar: UserDefaults = .standard,
                                    finns: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> URL? {
        hittaProgram(sokvag: installningar.string(forKey: "whisperSokvag"),
                     reserv: installningar.string(forKey: "whisperReserv"), finns: finns)
    }

    /// Som ovan, med inställningarnas värden givna; appen läser dem så i provläge (`<rot>/installningar.plist`).
    public static func hittaProgram(sokvag: String?, reserv: String?, fastaPlatser: Bool = true,
                                    finns: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> URL? {
        let kandidater = [sokvag, reserv] + (fastaPlatser ? ["/opt/homebrew/bin/whisper-cli", "/usr/local/bin/whisper-cli"] : [])
        for k in kandidater.compactMap({ $0 }) where !k.isEmpty && finns(k) { return URL(fileURLWithPath: k) }
        return nil
    }
}
