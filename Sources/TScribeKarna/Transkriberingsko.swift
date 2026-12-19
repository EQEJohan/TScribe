import Foundation

/// Ett jobb i kön (7.2): inspelningens mapp med det språk och den prompt som gällde när dialogen bekräftades.
public struct Kojobb: Equatable, Sendable, Identifiable {
    public let id: UUID
    public var mapp: URL
    public let sprak: String
    public let prompt: String?
    /// Ompackningens tid, för tidsraden i loggen (steg 9).
    public let ompackning: Double?

    public init(mapp: URL, sprak: String, prompt: String?, ompackning: Double? = nil, id: UUID = UUID()) {
        self.id = id; self.mapp = mapp; self.sprak = sprak; self.prompt = prompt; self.ompackning = ompackning
    }
}

public enum Jobbutfall: Equatable, Sendable { case klar, misslyckad, avbruten }

/// Kön (7.2): ett jobb i taget, i den ordning de lades till. Ett jobb som misslyckas eller avbryts
/// släpper fram nästa. Kön finns bara i minnet.
@MainActor
public final class Transkriberingsko {
    /// Utför ett jobb och ger utfallet. Avbrott begärs genom `avbrytPagaende`.
    public typealias Utforare = @MainActor (Kojobb) async -> Jobbutfall

    public private(set) var vantande: [Kojobb] = []
    public private(set) var pagaende: Kojobb?
    public var arTom: Bool { pagaende == nil && vantande.isEmpty }
    /// Sant medan whisper uppdateras eller kontrolleras (6.7, 7.2): inget nytt jobb startar, och de som
    /// läggs till väntar. Ett jobb som redan körs får köra klart.
    public var pausad = false {
        didSet { if !pausad, pagaende == nil, !vantande.isEmpty { Task { await korNasta() } } }
    }
    /// Alla jobb som inte är klara, det som körs först.
    public var alla: [Kojobb] { (pagaende.map { [$0] } ?? []) + vantande }

    private let utfor: Utforare
    private let avbrytPagaende: @MainActor () -> Void
    /// Anropas när kön ändras: ett jobb läggs till, startar eller blir klart.
    public var vidAndring: @MainActor () -> Void = {}
    /// Anropas när ett jobb är klart, misslyckat eller avbrutet.
    public var vidUtfall: @MainActor (Kojobb, Jobbutfall) -> Void = { _, _ in }

    public init(utfor: @escaping Utforare, avbrytPagaende: @escaping @MainActor () -> Void) {
        self.utfor = utfor
        self.avbrytPagaende = avbrytPagaende
    }

    public func laggTill(_ jobb: Kojobb) {
        vantande.append(jobb)
        vidAndring()
        if pagaende == nil, !pausad { Task { await korNasta() } }
    }

    /// Avbryter det jobb som körs; nästa startar.
    public func avbryt() {
        guard pagaende != nil else { return }
        avbrytPagaende()
    }

    /// Tömmer kön och avbryter det som körs.
    public func avbrytAlla() {
        let tomda = vantande
        vantande.removeAll()
        for j in tomda { vidUtfall(j, .avbruten) }
        vidAndring()
        avbryt()
    }

    /// Jobbets mapp kan byta namn medan det väntar (det som körs ändrar inte).
    public func uppdateraMapp(_ id: UUID, till mapp: URL) {
        if let i = vantande.firstIndex(where: { $0.id == id }) { vantande[i].mapp = mapp }
    }

    private func korNasta() async {
        while pagaende == nil, !pausad, !vantande.isEmpty {
            let jobb = vantande.removeFirst()
            pagaende = jobb
            vidAndring()
            let utfall = await utfor(jobb)
            pagaende = nil
            vidUtfall(jobb, utfall)
            vidAndring()
        }
    }
}
