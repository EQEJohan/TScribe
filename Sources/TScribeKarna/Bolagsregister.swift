import Foundation

/// Ett bolag och dess ordlista (6.4).
public struct Bolag: Codable, Equatable, Sendable {
    public var namn: String
    public var ordlista: String
    public var senastAnvand: Date

    public init(namn: String, ordlista: String, senastAnvand: Date) {
        self.namn = namn; self.ordlista = ordlista; self.senastAnvand = senastAnvand
    }
}

/// Bolagen och deras ordlistor i `ordlistor.json` (6.4, 9.2). Filen skrivs om i sin helhet vid varje
/// ändring, via en tillfällig fil. Går den inte att läsa börjar registret tomt och den trasiga filen
/// döps om till `ordlistor-trasig-<datum>.json`.
public final class Bolagsregister {
    public let fil: URL
    public private(set) var bolag: [Bolag] = []
    /// Satt när en trasig fil döptes om vid inläsningen.
    public private(set) var trasigFil: URL?

    private struct Innehall: Codable { var bolag: [Bolag] }

    /// `~/Library/Application Support/TScribe/ordlistor.json`.
    public static var standardfil: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TScribe/ordlistor.json")
    }

    public init(fil: URL, nu: Date = Date()) {
        self.fil = fil
        guard let data = try? Data(contentsOf: fil) else { return }
        do {
            bolag = try Self.avkodare.decode(Innehall.self, from: data).bolag
        } catch {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd_HH.mm.ss"
            let ny = fil.deletingLastPathComponent().appendingPathComponent("ordlistor-trasig-\(f.string(from: nu)).json")
            try? FileManager.default.moveItem(at: fil, to: ny)
            trasigFil = ny
        }
    }

    /// Bolagsnamn jämförs utan hänsyn till stora och små bokstäver och till blanktecken i början och slutet.
    public static func nyckel(_ namn: String) -> String {
        namn.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public func hitta(_ namn: String) -> Bolag? {
        let n = Self.nyckel(namn)
        guard !n.isEmpty else { return nil }
        return bolag.first { Self.nyckel($0.namn) == n }
    }

    /// Namnen, det senast använda först (7.3).
    public var namnSenastForst: [String] {
        bolag.sorted { $0.senastAnvand > $1.senastAnvand }.map(\.namn)
    }

    /// Bolaget används vid ett stopp. `ordlista` nil behåller den sparade (provlägets `stoppa` utan ordlista);
    /// en sträng, också en tom, ersätter den. Stavningen från första gången behålls. Sparar filen.
    @discardableResult
    public func anvand(namn: String, ordlista: String?, tid: Date = Date()) throws -> Bolag {
        let rent = namn.trimmingCharacters(in: .whitespacesAndNewlines)
        let n = Self.nyckel(rent)
        let b: Bolag
        if let i = bolag.firstIndex(where: { Self.nyckel($0.namn) == n }) {
            if let ordlista { bolag[i].ordlista = Ordlista.rensa(ordlista) }
            bolag[i].senastAnvand = tid
            b = bolag[i]
        } else {
            b = Bolag(namn: rent, ordlista: Ordlista.rensa(ordlista ?? ""), senastAnvand: tid)
            bolag.append(b)
        }
        try spara()
        return b
    }

    /// Inställningsfönstret (9.4): ändrar ett bolags ordlista utan att räkna det som använt.
    public func andraOrdlista(namn: String, till ordlista: String) throws {
        let n = Self.nyckel(namn)
        guard let i = bolag.firstIndex(where: { Self.nyckel($0.namn) == n }) else { return }
        bolag[i].ordlista = Ordlista.rensa(ordlista)
        try spara()
    }

    /// Inställningsfönstret: lägger till ett bolag med tom ordlista. Finns det redan händer ingenting.
    @discardableResult
    public func laggTill(namn: String, tid: Date = Date()) throws -> Bolag? {
        let rent = namn.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rent.isEmpty else { return nil }
        if let finns = hitta(rent) { return finns }
        let b = Bolag(namn: rent, ordlista: "", senastAnvand: tid)
        bolag.append(b)
        try spara()
        return b
    }

    /// Inställningsfönstret: tar bort ett bolag och dess ordlista.
    public func taBort(namn: String) throws {
        let n = Self.nyckel(namn)
        bolag.removeAll { Self.nyckel($0.namn) == n }
        try spara()
    }

    public func spara() throws {
        try FileManager.default.createDirectory(at: fil.deletingLastPathComponent(), withIntermediateDirectories: true)
        let kodare = JSONEncoder()
        kodare.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        kodare.dateEncodingStrategy = .iso8601
        let data = try kodare.encode(Innehall(bolag: bolag))
        let tillfallig = fil.deletingLastPathComponent().appendingPathComponent(".ordlistor-\(UUID().uuidString).json")
        try data.write(to: tillfallig)
        if FileManager.default.fileExists(atPath: fil.path) {
            _ = try FileManager.default.replaceItemAt(fil, withItemAt: tillfallig)
        } else {
            try FileManager.default.moveItem(at: tillfallig, to: fil)
        }
    }

    private static var avkodare: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
