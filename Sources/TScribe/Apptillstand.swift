import AppKit
import CoreGraphics
import CoreMedia
import TScribeKarna

/// Appens tillstånd. I steg 3: inspelningen (vilar eller spelar in). Kön kommer i steg 14 (7.2).
@MainActor
final class Apptillstand: ObservableObject {
    enum Inspelning: Equatable {
        case vilar
        case startar
        case spelarIn(mapp: URL, start: Date)
        case stoppar
    }

    @Published private(set) var inspelning: Inspelning = .vilar
    @Published private(set) var senasteFel: String?
    /// Tystnadsvakten har slagit till och ljudet har inte kommit tillbaka (2.5).
    @Published private(set) var tyst = false

    /// En modellhämtning som pågår (6.2).
    struct Hamtning: Equatable {
        let modell: Modell
        var mottaget: Int64 = 0
        var totalt: Int64 = 0
    }
    @Published private(set) var hamtning: Hamtning?
    /// En hämtare per språk, så att en avbruten hämtning kan återupptas med resumeData.
    private var hamtare: [String: Modellhamtare] = [:]
    /// Räknas upp en gång i sekunden under inspelning, så att menyn visar rätt tid när den öppnas.
    @Published private(set) var tick = 0
    /// Avbrutna inspelningar som hittades vid start (3.4). Menyraden kommer i steg 13.
    @Published private(set) var avbrutna: [URL] = []

    let provlage: Provlage?
    private let fangst: Ljudfangst = SkarmfangstLjud()
    private var skrivare: Filskrivare?
    private let vakenhet = Vakenhet()
    private var timer: Timer?

    let notiser: Notiser
    /// Bolagen och deras ordlistor (6.4); i provläge `<rot>/ordlistor.json`.
    let register: Bolagsregister
    /// Filen `upptagen` (9.2): finns så länge en inspelning pågår eller kön inte är tom.
    let upptagen: Upptagenmarkering
    /// Kontrollen och uppdateringen av appen (och i steg 19 av whisper).
    private(set) var underhall: Underhall!
    /// Det språk som är valt i menyn (6.5).
    @Published private(set) var sprak: String
    /// Den app som är vald i inställningarna (9.4).
    @Published private(set) var paketID: String
    /// Räknas upp när registret ändras, så att fönster som visar det ritas om.
    @Published private(set) var registerAndrat = 0

    init(provlage: Provlage?) {
        self.provlage = provlage
        Installningar.provfil = provlage?.rot.appendingPathComponent("installningar.plist")
        notiser = Notiser(provlage: provlage != nil)
        senastKlar = Installningar.senasteTranskript
        upptagen = Upptagenmarkering(fil: provlage.map { $0.rot.appendingPathComponent("upptagen") } ?? Upptagenmarkering.standardfil)
        register = Bolagsregister(fil: provlage.map { $0.rot.appendingPathComponent("ordlistor.json") } ?? Bolagsregister.standardfil)
        sprak = Installningar.sprak
        paketID = Installningar.fangstPaketID
        ko = nil
        if let provlage {
            Logg.skriv("Startad i provläge, rot \(provlage.rot.path)")
        } else {
            Logg.skriv("Startad")
        }
        ko = Transkriberingsko(utfor: { [unowned self] in await self.utforJobb($0) },
                               avbrytPagaende: { [unowned self] in self.avbrytPagaende() })
        ko.vidAndring = { [unowned self] in
            antalVantande = ko.vantande.count
            antalJobb = ko.alla.count
            uppdateraVakenhet()
            sokAvbrutna()
            skrivTillstand()
        }
        if let trasig = register.trasigFil { Logg.skriv("ordlistor.json gick inte att läsa; döpt om till \(trasig.lastPathComponent)") }
        sokAvbrutna()
        // Notisen vid start gäller en inspelning som avbröts mitt i, alltså en mapp med inspelning.mov (3.4, 8).
        if avbrutna.contains(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent(Inspelningsmapp.inspelning).path) }) {
            notiser.avbrutenVidStart()
        }
        underhall = Underhall(provlage: provlage != nil, kontroller: CommandLine.arguments.contains("--kontroller"),
                              notiser: notiser, upptagenfil: upptagen.fil,
                              arbetar: { [unowned self] in self.spelarIn || !self.ko.arTom })
        underhall.vidAndring = { [unowned self] in skrivTillstand() }
        underhall.vidFel = { [unowned self] kod in senasteFel = kod; skrivTillstand() }
        underhall.pausaKon = { [unowned self] p in ko.pausad = p; skrivTillstand() }
        skrivTillstand()
        // Modellen saknas vid start (avsnitt 8): notisen hör ihop med menyraden Hämta språkmodellen.
        let modell = Modell.forSprak(Installningar.sprak)
        if !modell.finns() { notiser.modellenSaknas(storlek: modell.storlekText) }
    }

    /// Letar efter mappar med inspelning.mov, eller ljud.m4a utan transkript (3.4, 9.1).
    func sokAvbrutna() {
        var aktiva = Set<URL>()
        if case let .spelarIn(mapp, _) = inspelning { aktiva.insert(mapp) }
        for j in ko?.alla ?? [] { aktiva.insert(j.mapp) }
        aktiva.formUnion(forbereds)
        avbrutna = Inspelningsmapp.avbrutna(i: transkriberingar, aktiva: aktiva)
        if !avbrutna.isEmpty {
            Logg.skriv("Avbrutna inspelningar: \(avbrutna.map(\.lastPathComponent).joined(separator: ", "))")
        }
    }

    /// ~/Transkriberingar, i provläge <rot>/Transkriberingar (9.1, 14.3).
    var transkriberingar: URL {
        provlage?.transkriberingar
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Transkriberingar", isDirectory: true)
    }

    // MARK: Inspelning

    func spelaIn(paketID: String) async {
        guard inspelning == .vilar else { return }
        senasteFel = nil
        // Behörigheten (10.5). I provläge frågar appen aldrig, utan räknar svaret som ett fel.
        if !CGPreflightScreenCaptureAccess() {
            if provlage != nil {
                misslyckades(Fangstfel.behorighetSaknas, paketID: paketID); return
            }
            if !CGRequestScreenCaptureAccess() {
                misslyckades(Fangstfel.behorighetSaknas, paketID: paketID); return
            }
        }
        // Disken (avsnitt 11): minst 1 GB ledigt för att spela in och transkribera.
        if let ledigt = Installningar.ledigtUtrymme(vid: transkriberingar), !Diskutrymme.rackerForStart(ledigt: ledigt) {
            Logg.skriv("För lite ledigt utrymme för att spela in: \(ledigt) byte")
            misslyckades(Fangstfel.diskNastanFull, paketID: paketID); return
        }
        inspelning = .startar
        let start = Date()
        let mapp: URL
        let skrivare: Filskrivare
        do {
            try FileManager.default.createDirectory(at: transkriberingar, withIntermediateDirectories: true)
            let namn = Mappnamn.ledigt(Mappnamn.startnamn(start), i: transkriberingar)
            mapp = transkriberingar.appendingPathComponent(namn, isDirectory: true)
            try FileManager.default.createDirectory(at: mapp, withIntermediateDirectories: false)
            skrivare = try Filskrivare(mapp: mapp) { [weak self] tyst in
                Task { @MainActor in self?.tystnad(tyst) }
            }
        } catch {
            Logg.skriv("Kunde inte skapa inspelningens mapp eller fil: \(error)")
            inspelning = .vilar
            misslyckades(error, paketID: paketID)
            return
        }
        do {
            try await fangst.starta(paketID: paketID, vidLjud: { b in skrivare.skriv(b) }, vidAvbrott: { [weak self] fel in
                Task { @MainActor in await self?.avbruten(fel) }
            })
        } catch {
            try? await skrivare.stang()   // ingen buffert har kommit: filen tas bort
            try? FileManager.default.removeItem(at: mapp)
            inspelning = .vilar
            misslyckades(error, paketID: paketID)
            return
        }
        self.skrivare = skrivare
        tyst = false
        tystnadsnotisSkickad = false
        fangstPaketID = paketID
        vakenhet.borja()
        vakenhet.hallSkarmenTand(true)
        inspelning = .spelarIn(mapp: mapp, start: start)
        uppdateraVakenhet()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sekund() }
        }
        Logg.skriv("Spelar in till \(mapp.path)")
        skrivTillstand()
    }

    /// Stoppar och stänger filen. I steg 3 inget mer; ompackningen kommer i steg 5.
    /// Stoppar: stänger filen, packar om den till ljud.m4a (3.3) och döper om mappen efter namnet (9.1).
    /// Bolag, ordlista och språk tas emot men används först i steg 11.
    func stoppa(_ val: Stoppval = Stoppval(), transkribera skaTranskriberas: Bool = true) async {
        guard case let .spelarIn(mapp, start) = inspelning else { return }
        stoppdialog?.stang()
        stoppdialog = nil
        inspelning = .stoppar
        await fangst.stoppa()
        await stangFil(mapp)
        let slutmapp = await efterStopp(mapp: mapp, start: start, namn: val.namn)
        let ompackning = ompackningstid
        inspelning = .vilar
        guard skaTranskriberas else { uppdateraVakenhet(); sokAvbrutna(); skrivTillstand(); return }
        // Jobbet läggs sist i kön, med det språk och den prompt som gällde när stoppet bekräftades (7.2).
        laggIKo(Kojobb(mapp: slutmapp, sprak: val.sprak, prompt: promptVidBekraftelse(val), ompackning: ompackning))
    }

    /// Bolaget och dess ordlista sparas när stoppet bekräftas (6.4, 7.3). Ger prompten, eller nil.
    private func promptVidBekraftelse(_ val: Stoppval) -> String? {
        guard let namn = val.bolag, !Bolagsregister.nyckel(namn).isEmpty else { return nil }
        do {
            let b = try register.anvand(namn: namn, ordlista: val.ordlista)
            registerAndrat &+= 1
            Logg.skriv("Bolaget \(b.namn): ordlista på \(b.ordlista.count) tecken")
            return Ordlista.prompt(b.ordlista)
        } catch {
            Logg.skriv("Ordlistorna kunde inte sparas: \(error)")
            return Ordlista.prompt(val.ordlista ?? register.hitta(namn)?.ordlista)
        }
    }

    // MARK: Avbrutna inspelningar (3.4, 7.2, 7.3)

    /// När mappen skapades, för menyraden `Transkribera avbruten inspelning (14 dec 14.32)`.
    static func skapad(_ mapp: URL) -> Date {
        (try? mapp.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
    }

    /// Avbrutna mappar som packas om just nu, innan de läggs i kön.
    private var forbereds: Set<URL> = []

    /// De fem senaste avbrutna, nyast överst, som inte ligger i kön (7.2).
    var avbrutnaIMenyn: [URL] {
        Array(avbrutna.filter { !forbereds.contains($0) }.prefix(5))
    }

    /// Visar dialogen i sin andra form för en avbruten inspelning.
    func visaAvbrutenDialog(_ mapp: URL) {
        if let stoppdialog { stoppdialog.visa(); return }
        let register = self.register
        let d = Stoppdialog(start: Self.skapad(mapp), sprak: sprak, tidigareBolag: register.namnSenastForst,
                            ordlistaFor: { register.hitta($0)?.ordlista },
                            avbrutenFran: Datumtext.kort(Self.skapad(mapp))) { [weak self] val in
            guard let self else { return }
            self.stoppdialog = nil
            if let val { Task { await self.transkriberaAvbruten(mapp, val) } }
        }
        stoppdialog = d
        d.visa()
    }

    /// Steg 2 och 3 i 3.3 på den avbrutna filen, omdöpning om ett namn gavs, och sedan transkribering (3.4).
    func transkriberaAvbruten(_ mapp: URL, _ val: Stoppval) async {
        guard !ko.alla.contains(where: { $0.mapp == mapp }), !forbereds.contains(mapp) else { return }
        Logg.skriv("Avbruten inspelning tas upp igen: \(mapp.lastPathComponent)")
        // Ompackningen görs genast, utanför kön (7.2).
        forbereds.insert(mapp)
        let slutmapp = await efterStopp(mapp: mapp, start: Self.skapad(mapp), namn: val.namn, behallNamnUtanNamn: true)
        let ompackning = ompackningstid
        forbereds.remove(mapp)
        laggIKo(Kojobb(mapp: slutmapp, sprak: val.sprak, prompt: promptVidBekraftelse(val), ompackning: ompackning))
    }

    // MARK: Språk (6.5)

    /// Väljer språk i menyn. Första gången Engelska väljs, och modellen saknas, hämtas den (6.2).
    func valjSprak(_ nytt: String) {
        guard nytt != sprak else { return }
        sprak = nytt
        Installningar.satt(nytt, for: "sprak")
        Logg.skriv("Språk: \(nytt)")
        let modell = Modell.forSprak(nytt)
        if !modell.finns() && hamtning == nil { Task { await hamtaModell(sprak: nytt) } }
    }

    // MARK: Inställningsfönstret (9.4)

    var spelarIn: Bool { if case .vilar = inspelning { return false } else { return true } }

    func valjApp(_ id: String) {
        guard !spelarIn, id != paketID else { return }
        paketID = id
        Installningar.satt(id, for: "fangstPaketID")
        Logg.skriv("App att spela in: \(id)")
    }

    func andraOrdlista(_ bolag: String, till ordlista: String) {
        do { try register.andraOrdlista(namn: bolag, till: ordlista) } catch { Logg.skriv("Ordlistorna kunde inte sparas: \(error)") }
        registerAndrat &+= 1
    }

    /// Ger bolagets namn som det står i registret, eller nil om namnet är tomt.
    func laggTillBolag(_ namn: String) -> String? {
        let b: Bolag?
        do { b = try register.laggTill(namn: namn) } catch { Logg.skriv("Ordlistorna kunde inte sparas: \(error)"); b = nil }
        registerAndrat &+= 1
        return b?.namn
    }

    func taBortBolag(_ namn: String) {
        do { try register.taBort(namn: namn); Logg.skriv("Bolaget \(namn) borttaget") } catch { Logg.skriv("Ordlistorna kunde inte sparas: \(error)") }
        registerAndrat &+= 1
    }

    // MARK: Jobbet (7.2, avsnitt 5 och 6)

    /// Det jobb som körs, för menyns ködel och tillståndsfilen.
    struct Jobb: Equatable {
        enum Steg: Equatable { case hamtarModell, forbereder, transkriberar(procent: Int?) }
        let mapp: URL
        var steg: Steg
        /// Mappens namn utan datum (7.2).
        var namn: String { Jobb.namn(mapp) }
        static func namn(_ mapp: URL) -> String {
            let n = mapp.lastPathComponent
            return n.count > 11 && n.dropFirst(10).first == "_" ? String(n.dropFirst(11)) : n
        }
    }
    @Published private(set) var jobb: Jobb?
    /// Kön (7.2). Skapas i init.
    private(set) var ko: Transkriberingsko!
    /// Antalet jobb som väntar, för menyns rad `I kö: …`.
    @Published private(set) var antalVantande = 0
    /// Antalet jobb som inte är klara, det som körs medräknat (ikonen, 7.1; frågorna vid Avsluta, 7.4).
    @Published private(set) var antalJobb = 0
    /// De transkript som blivit klara sedan start, i tur och ordning (tillståndsfilen, 14.3).
    private var klara: [URL] = []
    /// Tiden för den senaste ompackningen, för tidsraden i loggen (steg 9).
    private var ompackningstid: Double?
    private var transkriberare: Transkriberare?
    private var jobbAvbrutet = false
    /// Den app som spelas in, för notiserna (avsnitt 8).
    private var fangstPaketID = Installningar.fangstPaketID
    private var tystnadsnotisSkickad = false

    /// Utför ett jobb ur kön (7.2): modellen om den saknas, omvandlingen, whisper-cli.
    private func utforJobb(_ k: Kojobb) async -> Jobbutfall {
        let mapp = k.mapp, sprak = k.sprak, prompt = k.prompt, ompackning = k.ompackning
        jobbAvbrutet = false
        senasteFel = nil
        let modell = Modell.forSprak(sprak)
        defer {
            jobb = nil
            transkriberare = nil
        }
        // Saknas modellen hämtas den nu; inspelningen ligger redan säkert på disk (6.2).
        if !modell.finns() {
            jobb = Jobb(mapp: mapp, steg: .hamtarModell)
            skrivTillstand()
            await hamtaModell(sprak: sprak)
            guard modell.finns(), !jobbAvbrutet else {
                Logg.skriv("Transkriberingen av \(mapp.lastPathComponent) gjordes inte: modellen saknas")
                if jobbAvbrutet { return .avbruten }
                if senasteFel == "modellhamtningMisslyckades" { notiser.modellenKundeInteHamtas(mapp: mapp) }
                return .misslyckad
            }
        }
        jobb = Jobb(mapp: mapp, steg: .forbereder)
        skrivTillstand()

        let m4a = mapp.appendingPathComponent(Inspelningsmapp.ljud)
        let mov = mapp.appendingPathComponent(Inspelningsmapp.inspelning)
        let wav = mapp.appendingPathComponent(Inspelningsmapp.ljud16k)
        let kalla = FileManager.default.fileExists(atPath: m4a.path) ? m4a : mov
        var borjan = Date()
        var ljudlangd = 0.0
        var omvandling = 0.0
        do {
            let langd = try await Omvandlare.omvandla(kalla, till: wav)
            ljudlangd = langd
            omvandling = Date().timeIntervalSince(borjan)
            Logg.skriv(String(format: "Omvandlad till 16 kHz: %.1f s ljud på %.1f s", langd, Date().timeIntervalSince(borjan)))
        } catch {
            Logg.skriv("Omvandlingen till 16 kHz misslyckades: \(error)")
            senasteFel = "omvandlingMisslyckades"
            notiser.transkriberingenMisslyckades(mapp: mapp)
            return .misslyckad
        }
        if jobbAvbrutet { try? FileManager.default.removeItem(at: wav); return .avbruten }

        guard let program = Installningar.whisperProgram() else {
            try? FileManager.default.removeItem(at: wav)
            Logg.skriv("whisper-cli saknas")
            senasteFel = "whisperSaknas"
            if provlage == nil { visaWhisperSaknas() }
            return .misslyckad
        }
        var anrop = WhisperAnrop(program: program, modell: modell.fil(), ljud: wav, sprak: sprak,
                                 utfil: mapp.appendingPathComponent("transkript"), prompt: prompt)
        // Utan --carry-initial-prompt i den installerade versionen verkar ordlistan bara i början (6.3, 6.7).
        if Installningar.strang("whisperKontrollUtfall") == "godkandUtanCarry" && program.path != Installningar.strang("whisperReserv") {
            anrop.bararPrompt = false
        }
        let logg = Logg.mapp.appendingPathComponent(Transkriberare.loggnamn())
        let t = Transkriberare(anrop: anrop, logg: logg) { [weak self] procent in
            Task { @MainActor in self?.forloppTranskribering(procent) }
        }
        transkriberare = t
        jobb = Jobb(mapp: mapp, steg: .transkriberar(procent: nil))
        skrivTillstand()
        borjan = Date()
        do {
            try await t.kor()
            try? FileManager.default.removeItem(at: wav)
            let txt = mapp.appendingPathComponent(Inspelningsmapp.transkriptText)
            senastKlar = txt
            Installningar.senasteTranskript = txt
            let kortades = Ordlista.kortades(whisperlogg: (try? String(contentsOf: logg, encoding: .utf8)) ?? "")
            if kortades { Logg.skriv("Ordlistan var för lång för modellen; början kom inte med") }
            notiser.transkriptKlart(mapp: mapp, txt: txt, sekunder: ljudlangd, ordlistanKortades: kortades)
            let whisper = Date().timeIntervalSince(borjan)
            Logg.skriv(String(format: "Transkriberat %@ på %.1f s", mapp.lastPathComponent, whisper))
            // Tidsraden (steg 9): ompackning, omvandling och whisper-cli var för sig, och ljudets längd.
            Logg.skriv(String(format: "Tider för %@: ljud %.1f min, ompackning %@, omvandling %.1f s, whisper-cli %.1f s (%.2f × realtid)",
                              mapp.lastPathComponent, ljudlangd / 60,
                              ompackning.map { String(format: "%.1f s", $0) } ?? "–", omvandling, whisper,
                              ljudlangd > 0 ? whisper / ljudlangd : 0))
            klara.append(txt)
            return .klar
        } catch Transkriberare.Fel.avbruten {
            try? FileManager.default.removeItem(at: wav)
            Logg.skriv("Transkriberingen av \(mapp.lastPathComponent) avbröts; ljudet behålls")
            return .avbruten
        } catch {
            // Ljudet och loggen behålls, ljud-16k.wav tas bort (avsnitt 11).
            try? FileManager.default.removeItem(at: wav)
            Logg.skriv("whisper-cli misslyckades för \(mapp.lastPathComponent): \(error); logg \(logg.path)")
            senasteFel = "whisperMisslyckades"
            notiser.transkriberingenMisslyckades(mapp: mapp)
            return .misslyckad
        }
    }

    private func forloppTranskribering(_ procent: Int) {
        guard var j = jobb, case .transkriberar = j.steg else { return }
        j.steg = .transkriberar(procent: procent)
        jobb = j
    }

    /// Avbryter det jobb som körs (7.2); nästa i kön startar. Ljudet behålls, och inspelningen hamnar
    /// bland de avbrutna.
    func avbrytJobb() { ko.avbryt() }

    /// Tömmer kön och avbryter det som körs (7.2).
    func avbrytAllaJobb() { ko.avbrytAlla() }

    /// När appen går ner: whisper-cli avslutas, och det pågående jobbets ljud-16k.wav tas bort direkt,
    /// eftersom appen inte väntar på att processen ska avslutas (7.4). whisper-cli skriver sina utfiler
    /// först när det är klart, så ett avbrutet jobb lämnar inga. Jobben blir avbrutna inspelningar.
    func vidAvslut() {
        let mapp = ko.pagaende?.mapp
        ko.avbrytAlla()
        if let mapp { try? FileManager.default.removeItem(at: mapp.appendingPathComponent(Inspelningsmapp.ljud16k)) }
        upptagen.satt(false)
    }

    /// Kön anropar detta för att avbryta det jobb som körs.
    private func avbrytPagaende() {
        jobbAvbrutet = true
        if case .hamtarModell = jobb?.steg { avbrytHamtning() }
        transkriberare?.avbryt()
    }

    /// Macen hålls vaken så länge en inspelning pågår eller kön inte är tom (avsnitt 4, 7.2).
    private func uppdateraVakenhet() {
        let arbetar = spelarIn || !ko.arTom
        if arbetar { vakenhet.borja() } else { vakenhet.slappa() }
        upptagen.satt(arbetar)
    }

    /// Lägger ett jobb sist i kön.
    private func laggIKo(_ k: Kojobb) {
        Logg.skriv("I kön: \(k.mapp.lastPathComponent) (\(k.sprak)\(k.prompt == nil ? "" : ", med ordlista"))")
        ko.laggTill(k)
    }

    @Published private(set) var senastKlar: URL?

    private func visaWhisperSaknas() {
        let ruta = NSAlert()
        ruta.alertStyle = .warning
        ruta.messageText = "whisper-cli är inte installerat."
        ruta.informativeText = "Öppna Terminal och kör: brew install whisper-cpp. Ljudet är sparat; välj sedan Transkribera avbruten inspelning."
        ruta.addButton(withTitle: "Kopiera kommandot")
        ruta.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        if ruta.runModal() == .alertFirstButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("brew install whisper-cpp", forType: .string)
        }
    }

    /// Ompackningen (3.3 punkt 2–3) och omdöpningen. Misslyckas ompackningen ligger inspelning.mov kvar
    /// och används som källa senare (avsnitt 11). Ger mappens sökväg efteråt.
    private func efterStopp(mapp: URL, start: Date, namn: String?, behallNamnUtanNamn: Bool = false) async -> URL {
        ompackningstid = nil
        if FileManager.default.fileExists(atPath: mapp.appendingPathComponent(Inspelningsmapp.inspelning).path) {
            let borjan = Date()
            do {
                let r = try await Ompackare.packaOm(mapp: mapp)
                ompackningstid = Date().timeIntervalSince(borjan)
                Logg.skriv(String(format: "Ompackad till ljud.m4a: %.1f s ljud på %.1f s%@", r.langd,
                                  Date().timeIntervalSince(borjan), r.kodadesOm ? " (omkodad)" : ""))
            } catch {
                Logg.skriv("Ompackningen till m4a misslyckades, inspelning.mov behålls: \(error)")
            }
        }
        // En avbruten inspelning utan nytt namn behåller det namn mappen har.
        if behallNamnUtanNamn && Mappnamn.rensa(namn ?? "").isEmpty { return mapp }
        let onskat = Mappnamn.namn(start: start, namn: namn)
        guard onskat != mapp.lastPathComponent else { return mapp }
        let foralder = mapp.deletingLastPathComponent()
        let ny = foralder.appendingPathComponent(Mappnamn.ledigt(onskat, i: foralder, utom: mapp), isDirectory: true)
        do {
            try FileManager.default.moveItem(at: mapp, to: ny)
            Logg.skriv("Mappen döptes om till \(ny.lastPathComponent)")
            return ny
        } catch {
            Logg.skriv("Mappen kunde inte döpas om till \(ny.lastPathComponent): \(error)")
            return mapp
        }
    }

    // MARK: Modellhämtning (6.2)

    func hamtaModell(sprak: String) async {
        let modell = Modell.forSprak(sprak)
        guard hamtning == nil else { return }
        if modell.finns() {
            Logg.skriv("Modellen \(modell.filnamn) finns redan; hämtas inte")
            return
        }
        senasteFel = nil
        hamtning = Hamtning(modell: modell)
        skrivTillstand()
        let h = hamtare[sprak] ?? Modellhamtare(modell: modell) { [weak self] mottaget, totalt in
            Task { @MainActor in self?.forlopp(mottaget, totalt) }
        }
        hamtare[sprak] = h
        let borjan = Date()
        do {
            try await h.hamta()
            hamtare[sprak] = nil
            Logg.skriv(String(format: "Modellen %@ är hämtad och kontrollerad på %.0f s", modell.filnamn,
                              Date().timeIntervalSince(borjan)))
        } catch Modellhamtare.Fel.avbruten {
            Logg.skriv("Modellhämtningen avbröts")
        } catch let Modellhamtare.Fel.forLiteUtrymme(behovs, ledigt) {
            hamtare[sprak] = nil
            Logg.skriv("För lite utrymme för modellen: behövs \(behovs), ledigt \(ledigt)")
            senasteFel = "forLiteUtrymme"
            if provlage == nil {
                let ruta = NSAlert()
                ruta.alertStyle = .warning
                ruta.messageText = "Det finns inte plats för språkmodellen."
                ruta.informativeText = "Den är \(modell.storlekText). Frigör utrymme och försök igen."
                ruta.addButton(withTitle: "OK")
                NSApp.activate(ignoringOtherApps: true)
                ruta.runModal()
            }
        } catch {
            Logg.skriv("Modellhämtningen misslyckades: \(error)")
            senasteFel = "modellhamtningMisslyckades"
            // Notisen i avsnitt 11 kommer i steg 10.
        }
        hamtning = nil
        skrivTillstand()
    }

    func avbrytHamtning() {
        guard let hamtning else { return }
        hamtare[hamtning.modell.sprak]?.avbryt()
    }

    private func forlopp(_ mottaget: Int64, _ totalt: Int64) {
        guard var h = hamtning else { return }
        // Menyn behöver inte fler uppdateringar än en per tiotal megabyte.
        guard mottaget - h.mottaget >= 10_000_000 || mottaget == totalt || h.totalt != totalt else { return }
        h.mottaget = mottaget
        h.totalt = totalt
        hamtning = h
    }

    // MARK: Stoppdialogen (7.3)

    private var stoppdialog: Stoppdialog?

    /// Öppnar stoppdialogen. Inspelningen fortsätter medan den är öppen.
    func visaStoppdialog() {
        guard case let .spelarIn(_, start) = inspelning else { return }
        if let stoppdialog { stoppdialog.visa(); return }
        let register = self.register
        let d = Stoppdialog(start: start, sprak: sprak, tidigareBolag: register.namnSenastForst,
                            ordlistaFor: { register.hitta($0)?.ordlista }) { [weak self] val in
            guard let self else { return }
            self.stoppdialog = nil
            if let val { Task { await self.stoppa(val) } }
        }
        stoppdialog = d
        d.visa()
    }

    /// Varje sekund under inspelningen: menyns klocka, och var 30:e sekund disken (avsnitt 11).
    private func sekund() {
        tick &+= 1
        guard case .spelarIn = inspelning else { return }
        if let fel = skrivare?.fel {
            Logg.skriv("Filen kunde inte skrivas: \(fel)")
            Task { await systemstopp(orsak: "Disken är full. Ljudet fram till dess är sparat.", stoppaStrommen: true) }
            return
        }
        guard tick % Diskutrymme.kontrollintervall == 0,
              let ledigt = Installningar.ledigtUtrymme(vid: transkriberingar), Diskutrymme.masteStoppa(ledigt: ledigt)
        else { return }
        Logg.skriv("Disken är nästan full under inspelningen: \(ledigt) byte ledigt; inspelningen stoppas")
        Task { await systemstopp(orsak: "Disken är full. Ljudet fram till dess är sparat.", stoppaStrommen: true) }
    }

    /// Strömmen stoppades av systemet (11). Är appen borta avslutades den; är den kvar avbröts strömmen
    /// av något annat, till exempel att Macen somnade.
    private func avbruten(_ fel: Error?) async {
        let app = Appnamn.namn(fangstPaketID)
        let igang = !NSRunningApplication.runningApplications(withBundleIdentifier: fangstPaketID).isEmpty
        await systemstopp(orsak: igang ? "Inspelningen avbröts. Ljudet fram till dess är sparat."
                                       : "\(app) avslutades. Ljudet fram till dess är sparat.",
                          stoppaStrommen: false)
    }

    /// Avslutar inspelningen utan dialog; mappen hamnar bland de avbrutna, och kön påverkas inte (11).
    private func systemstopp(orsak: String, stoppaStrommen: Bool) async {
        guard case let .spelarIn(mapp, start) = inspelning else { return }
        stoppdialog?.stang()
        stoppdialog = nil
        inspelning = .stoppar
        if stoppaStrommen { await fangst.stoppa() }
        await stangFil(mapp)
        let slutmapp = await efterStopp(mapp: mapp, start: start, namn: nil)
        inspelning = .vilar
        uppdateraVakenhet()
        sokAvbrutna()
        skrivTillstand()
        Logg.skriv("Inspelningen stoppades: \(orsak)")
        notiser.inspelningenStoppades(mapp: slutmapp, orsak: orsak)
    }

    private func stangFil(_ mapp: URL) async {
        vakenhet.hallSkarmenTand(false)
        timer?.invalidate()
        timer = nil
        tyst = false
        // Släpps när transkriberingen är klar, när den finns (steg 8); tills dess vid stopp (avsnitt 4).
        guard let skrivare else { return }
        self.skrivare = nil
        do {
            try await skrivare.stang()
            Logg.skriv(String(format: "Filen stängd: %.1f s, %d tappade buffertar", skrivare.langd, skrivare.tappadeBuffertar))
        } catch Filskrivare.Fel.ingetLjud {
            Logg.skriv("Inget ljud kom under inspelningen; ingen fil sparades i \(mapp.lastPathComponent)")
        } catch {
            Logg.skriv("Filen kunde inte stängas: \(error)")
        }
    }

    private func tystnad(_ tyst: Bool) {
        guard case .spelarIn = inspelning else { return }
        self.tyst = tyst
        Logg.skriv(tyst ? "Tystnadsvakten slog till: inget ljud på 20 sekunder" : "Ljudet kom tillbaka")
        // Notisen skickas en gång per inspelning (2.5, avsnitt 8).
        if tyst && !tystnadsnotisSkickad {
            tystnadsnotisSkickad = true
            notiser.tystnad(app: Appnamn.namn(fangstPaketID))
        }
        skrivTillstand()
    }

    // MARK: Fel

    private func misslyckades(_ fel: Error, paketID: String) {
        let kod = (fel as? Fangstfel)?.kod ?? "annat"
        Logg.skriv("Inspelningen startade inte: \(kod) (\(fel))")
        senasteFel = kod
        if provlage != nil { skrivTillstand(); return }
        visaVarning(fel, paketID: paketID)
    }

    /// Varningsrutorna i avsnitt 11, för de två fel som steg 3 kan ge.
    private func visaVarning(_ fel: Error, paketID: String) {
        let ruta = NSAlert()
        ruta.alertStyle = .warning
        switch fel as? Fangstfel {
        case .appenArInteIgang:
            let app = Appnamn.namn(paketID)
            ruta.messageText = "\(app) är inte igång."
            ruta.informativeText = "Starta \(app) och sändningen, och välj sedan Spela in igen."
            ruta.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            ruta.runModal()
        case .behorighetSaknas:
            ruta.messageText = "TScribe får inte spela in ljud."
            ruta.informativeText = "Öppna Systeminställningar ▸ Integritet och säkerhet ▸ Inspelning av skärm och systemljud och slå på TScribe. Starta sedan om TScribe."
            ruta.addButton(withTitle: "Öppna Systeminställningar")
            ruta.addButton(withTitle: "Avbryt")
            NSApp.activate(ignoringOtherApps: true)
            if ruta.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        case .diskNastanFull:
            ruta.messageText = "Disken är nästan full."
            ruta.informativeText = "Det behövs minst 1 GB ledigt för att spela in och transkribera."
            ruta.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            ruta.runModal()
        case nil:
            // Mappen eller filen kunde inte skapas: inget fel i avsnitt 11 täcker det; loggen har orsaken.
            break
        }
    }

    // MARK: Provläge

    func hantera(_ url: URL) {
        guard let provlage else {
            Logg.skriv("URL-kommando utanför provläge, struntar i det: \(url.absoluteString)")
            return
        }
        guard let k = Provlage.Kommando(url) else {
            Logg.skriv("Okänt URL-kommando: \(url.absoluteString)"); return
        }
        Logg.skriv("Provläge: \(k.namn) \(k.parametrar)")
        _ = provlage
        switch k.namn {
        case "spela-in":
            Task { await spelaIn(paketID: k.parametrar["paket"] ?? Installningar.fangstPaketID) }
        case "stoppa":
            let p = k.parametrar
            Task { await stoppa(Stoppval(namn: p["namn"], bolag: p["bolag"], ordlista: p["ordlista"],
                                         sprak: p["sprak"] ?? Installningar.sprak)) }
        case "transkribera-avbruten":
            // Utan `mapp` tas den senaste avbrutna (14.3). Övriga parametrar som för stoppa.
            let p = k.parametrar
            let mapp = p["mapp"].map { transkriberingar.appendingPathComponent($0) } ?? avbrutna.first
            guard let mapp else { Logg.skriv("transkribera-avbruten: ingen avbruten inspelning"); return }
            Task { await transkriberaAvbruten(mapp, Stoppval(namn: p["namn"], bolag: p["bolag"], ordlista: p["ordlista"],
                                                             sprak: p["sprak"] ?? Installningar.sprak)) }
        case "hamta-modell":
            Task { await hamtaModell(sprak: k.parametrar["sprak"] ?? Installningar.sprak) }
        case "avbryt":
            if k.parametrar["alla"] == "1" { avbrytAllaJobb() }
            else if !ko.arTom { avbrytJobb() } else { avbrytHamtning() }
        case "kontrollera":
            if k.parametrar["vad"] == "app" { Task { await underhall.kontrolleraApp() } }
            else if k.parametrar["vad"] == "whisper" { Task { await underhall.kontrolleraWhisper() } }
            else { Logg.skriv("kontrollera: okänt vad=\(k.parametrar["vad"] ?? "")") }
        case "uppdatera-whisper":
            senasteFel = nil
            underhall.uppdateraWhisper()
        case "uppdatera-app":
            senasteFel = nil
            underhall.uppdateraApp()
        case "avsluta":
            NSApp.terminate(nil)
        default:
            Logg.skriv("Okänt kommando i provläge: \(k.namn)")
        }
    }

    private func skrivTillstand() {
        guard let provlage else { return }
        var t = Provlage.Tillstand(tillstand: "redo", mapp: nil, fel: senasteFel, senastKlar: senastKlar?.path,
                                   avbrutna: avbrutna.map(\.path), tyst: tyst)
        let arbetar = hamtning != nil || !(ko?.arTom ?? true)
        if case let .spelarIn(mapp, _) = inspelning {
            t.tillstand = arbetar ? "spelarInOchArbetar" : "spelarIn"; t.mapp = mapp.path
        } else if arbetar {
            t.tillstand = "arbetar"
        } else if senasteFel != nil {
            t.tillstand = "fel"
        }
        t.ko = (ko?.alla ?? []).map { j in
            let steg: String
            if j.id == ko?.pagaende?.id, let jobb {
                switch jobb.steg {
                case .hamtarModell: steg = "hamtarModell"
                case .forbereder: steg = "forbereder"
                case .transkriberar: steg = "transkriberar"
                }
            } else {
                steg = j.id == ko?.pagaende?.id ? "forbereder" : "vantar"
            }
            return Provlage.Kopost(mapp: j.mapp.path, steg: steg)
        }
        t.klara = klara.map(\.path)
        if let u = underhall {
            t.app = Provlage.Appfalt(commit: u.version.commit, tillganglig: u.appTillganglig?.commit,
                                     steg: u.appUppdateras ? "uppdaterar" : nil)
            t.whisper = Provlage.Whisperfalt(installerad: u.whisperInstallerad, tillganglig: u.whisperTillganglig,
                                             steg: u.whisperSteg?.rawValue, kontroll: u.whisperUtfall)
        }
        provlage.skriv(t)
    }

    /// Kallas när appen avslutas: stänger filen ordentligt (7.4).
    /// Vid Avsluta under inspelning stängs filen ordentligt, men inget transkriberas nu (7.4).
    func avslutas() async {
        if case .spelarIn = inspelning { await stoppa(transkribera: false) }
    }
}

/// Inställningarna i 9.3 som steg 3 behöver.
/// Inställningarna (avsnitt 9.3). I provläge ligger de i `<rot>/installningar.plist` i stället för i
/// appens vanliga inställningar, så att proven inte rör ägarens (14.3, Avvikelser steg 10).
enum Installningar {
    /// Sätts en gång vid start, innan något läser inställningarna.
    nonisolated(unsafe) static var provfil: URL?

    static func strang(_ nyckel: String) -> String? {
        if let provfil {
            return (NSDictionary(contentsOf: provfil) as? [String: Any])?[nyckel] as? String
        }
        return UserDefaults.standard.string(forKey: nyckel)
    }

    static func satt(_ varde: String?, for nyckel: String) {
        if let provfil {
            var d = (NSDictionary(contentsOf: provfil) as? [String: Any]) ?? [:]
            d[nyckel] = varde
            (d as NSDictionary).write(to: provfil, atomically: true)
        } else {
            UserDefaults.standard.set(varde, forKey: nyckel)
        }
    }

    /// whisper-cli enligt 6.1. I provläge kan `whisperUtanFastaPlatser` = `1` stänga av de fasta platserna,
    /// så att felet whisperSaknas går att framkalla (steg 15).
    static func whisperProgram() -> URL? {
        // Med en egen brewSokvag (testerna, 9.3) räknas dess prefix som första fasta plats.
        // Ordningen i 6.1: whisperSokvag, whisperReserv, de fasta platserna.
        let utanFasta = provfil != nil && strang("whisperUtanFastaPlatser") == "1"
        if let brew = strang("brewSokvag") {
            let cli = Brew.whisperCli(brew: brew)
            return WhisperAnrop.hittaProgram(sokvag: strang("whisperSokvag"), reserv: strang("whisperReserv"), fastaPlatser: false)
                ?? (FileManager.default.isExecutableFile(atPath: cli.path) ? cli : nil)
        }
        return WhisperAnrop.hittaProgram(sokvag: strang("whisperSokvag"), reserv: strang("whisperReserv"), fastaPlatser: !utanFasta)
    }

    static var brew: String { strang("brewSokvag") ?? Brew.standardsokvag }

    /// Inställningarna som ett lager för kärnans WhisperUppdatering.
    static let lager: Installningslager = Applager()

    /// Ledigt diskutrymme där inspelningarna hamnar. I provläge kan `provLedigtUtrymme` (byte, som text)
    /// låtsas att disken är full (steg 15); värdet läses om vid varje kontroll.
    static func ledigtUtrymme(vid url: URL) -> Int64? {
        if provfil != nil, let s = strang("provLedigtUtrymme"), let v = Int64(s) { return v }
        return Diskutrymme.ledigt(vid: url)
    }

    /// En tidpunkt sparad som ISO 8601-text.
    static func datum(_ nyckel: String) -> Date? { strang(nyckel).flatMap { ISO8601DateFormatter().date(from: $0) } }
    static func iso(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }

    static var fangstPaketID: String { strang("fangstPaketID") ?? "com.apple.Safari" }
    static var sprak: String { strang("sprak") ?? "sv" }

    /// Sökvägen till det transkript som blev klart senast (avsnitt 8, 9.3).
    static var senasteTranskript: URL? {
        get { strang("senasteTranskript").map { URL(fileURLWithPath: $0) } }
        set { satt(newValue?.path, for: "senasteTranskript") }
    }
}

final class Applager: Installningslager, @unchecked Sendable {
    func strang(_ nyckel: String) -> String? { Installningar.strang(nyckel) }
    func satt(_ varde: String?, for nyckel: String) { Installningar.satt(varde, for: nyckel) }
}

enum Appnamn {
    /// Appens namn för menyraderna, hämtat från appen med paket-id:t.
    static func namn(_ paketID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: paketID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return paketID
    }
}

/// Det som stoppdialogen, eller provlägets stoppa, skickar med (7.3).
struct Stoppval {
    var namn: String?
    var bolag: String?
    var ordlista: String?
    var sprak: String = Installningar.sprak
}
