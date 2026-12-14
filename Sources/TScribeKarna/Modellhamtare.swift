import Foundation

/// Modellfilerna (6.2).
public struct Modell: Sendable, Equatable {
    public let sprak: String
    public let filnamn: String
    public let kalla: URL
    /// Storleken som den står i menyn, ordagrant (7.2).
    public let storlekText: String
    /// Ungefärlig storlek i byte, för kontrollen av ledigt utrymme innan hämtningen.
    public let ungefarligStorlek: Int64

    public static let svenska = Modell(
        sprak: "sv", filnamn: "kb-whisper-large.bin",
        kalla: URL(string: "https://huggingface.co/KBLab/kb-whisper-large/resolve/main/ggml-model.bin")!,
        storlekText: "3,1 GB", ungefarligStorlek: 3_095_033_483)
    public static let engelska = Modell(
        sprak: "en", filnamn: "whisper-large-v3.bin",
        kalla: URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3.bin")!,
        storlekText: "2,9 GB", ungefarligStorlek: 3_095_033_483)

    public static func forSprak(_ sprak: String) -> Modell { sprak == "en" ? engelska : svenska }

    public static let mapp = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("TScribe/Modeller", isDirectory: true)

    public func fil(i mapp: URL = Modell.mapp) -> URL { mapp.appendingPathComponent(filnamn) }
    public func finns(i mapp: URL = Modell.mapp) -> Bool { FileManager.default.fileExists(atPath: fil(i: mapp).path) }
}

/// Kontrollen efter hämtning (6.2): storleken är serverns Content-Length, och filen börjar med
/// ggml-formatets kännetecken, fyra byte som läses som texten "lmgg".
public enum Modellkontroll {
    public enum Fel: Error, Equatable {
        case felStorlek(fil: Int64, vantad: Int64)
        case felInledning(String)
        case kanInteLasa
    }

    public static let kannetecken = Data("lmgg".utf8)

    public static func kontrollera(_ fil: URL, vantadStorlek: Int64) throws {
        guard let attr = try? FileManager.default.attributesOfItem(atPath: fil.path),
              let storlek = (attr[.size] as? NSNumber)?.int64Value else { throw Fel.kanInteLasa }
        guard vantadStorlek > 0, storlek == vantadStorlek else { throw Fel.felStorlek(fil: storlek, vantad: vantadStorlek) }
        guard let h = try? FileHandle(forReadingFrom: fil) else { throw Fel.kanInteLasa }
        defer { try? h.close() }
        let borjan = (try? h.read(upToCount: 4)) ?? Data()
        guard borjan == kannetecken else {
            throw Fel.felInledning(String(decoding: borjan, as: UTF8.self))
        }
    }
}

/// Hämtar en modell med URLSession till `<namn>.bin.del`, kontrollerar den och döper om den när den är hel (6.2).
/// En avbruten hämtning återupptas med resumeData om servern stöder det, så länge samma hämtare används.
public final class Modellhamtare: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    public enum Fel: Error {
        case avbruten
        case forLiteUtrymme(behovs: Int64, ledigt: Int64)
        case natverk(String)
        case kontroll(Modellkontroll.Fel)
        case filfel(String)
    }

    public let modell: Modell
    public let mapp: URL
    private let vidForlopp: @Sendable (Int64, Int64) -> Void
    private let las = NSLock()
    private var session: URLSession!
    private var uppgift: URLSessionDownloadTask?
    private var fortsattning: CheckedContinuation<Void, Error>?
    private var aterupptagning: Data?
    private var avbrytBegart = false
    private var resultat: Result<Void, Error>?

    public init(modell: Modell, mapp: URL = Modell.mapp, vidForlopp: @escaping @Sendable (Int64, Int64) -> Void) {
        self.modell = modell
        self.mapp = mapp
        self.vidForlopp = vidForlopp
        super.init()
        session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
    }

    public var del: URL { mapp.appendingPathComponent(modell.filnamn + ".del") }

    /// Ledigt utrymme som räcker: modellens storlek plus 1 GB (avsnitt 11).
    public static func kontrolleraUtrymme(behovs: Int64, ledigt: Int64) throws {
        if ledigt < behovs + 1_000_000_000 { throw Fel.forLiteUtrymme(behovs: behovs + 1_000_000_000, ledigt: ledigt) }
    }

    public func hamta() async throws {
        try FileManager.default.createDirectory(at: mapp, withIntermediateDirectories: true)
        let ledigt = (try? mapp.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage) ?? Int64.max
        try Self.kontrolleraUtrymme(behovs: modell.ungefarligStorlek, ledigt: ledigt)

        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            las.lock()
            avbrytBegart = false
            resultat = nil
            fortsattning = k
            let u: URLSessionDownloadTask
            if let data = aterupptagning {
                u = session.downloadTask(withResumeData: data)
                Logg.skriv("Modellhämtning: återupptar \(modell.filnamn)")
            } else {
                u = session.downloadTask(with: modell.kalla)
                Logg.skriv("Modellhämtning: börjar \(modell.filnamn) från \(modell.kalla.absoluteString)")
            }
            aterupptagning = nil
            uppgift = u
            las.unlock()
            u.resume()
        }
    }

    public func avbryt() {
        las.lock()
        avbrytBegart = true
        let u = uppgift
        las.unlock()
        u?.cancel(byProducingResumeData: { [weak self] data in
            guard let self else { return }
            self.las.lock()
            self.aterupptagning = data
            self.las.unlock()
            Logg.skriv("Modellhämtning avbruten; \(data == nil ? "går inte att återuppta" : "kan återupptas")")
        })
    }

    // MARK: URLSessionDownloadDelegate

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                           didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                           totalBytesExpectedToWrite: Int64) {
        vidForlopp(totalBytesWritten, totalBytesExpectedToWrite)
    }

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                           didResumeAtOffset fileOffset: Int64, expectedTotalBytes: Int64) {
        Logg.skriv("Modellhämtning: servern återupptog vid \(fileOffset) av \(expectedTotalBytes) byte")
    }

    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                           didFinishDownloadingTo plats: URL) {
        // Filen på `plats` tas bort när metoden returnerar, så den flyttas genast.
        var r: Result<Void, Error>
        let vantad = (downloadTask.response as? HTTPURLResponse)?.expectedContentLength ?? -1
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        if status != 200 && status != 206 {
            r = .failure(Fel.natverk("HTTP \(status)"))
        } else {
            do {
                try? FileManager.default.removeItem(at: del)
                try FileManager.default.moveItem(at: plats, to: del)
                do {
                    try Modellkontroll.kontrollera(del, vantadStorlek: vantad > 0 ? vantad : downloadTask.countOfBytesExpectedToReceive)
                } catch let f as Modellkontroll.Fel {
                    try? FileManager.default.removeItem(at: del)
                    throw Fel.kontroll(f)
                }
                let mal = modell.fil(i: mapp)
                try? FileManager.default.removeItem(at: mal)
                try FileManager.default.moveItem(at: del, to: mal)
                r = .success(())
            } catch let f as Fel {
                r = .failure(f)
            } catch {
                r = .failure(Fel.filfel("\(error)"))
            }
        }
        las.lock(); resultat = r; las.unlock()
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        las.lock()
        let k = fortsattning
        fortsattning = nil
        uppgift = nil
        let avbrutet = avbrytBegart
        var r = resultat ?? .success(())
        if let error {
            if avbrutet || (error as? URLError)?.code == .cancelled {
                r = .failure(Fel.avbruten)
            } else {
                if let data = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                    aterupptagning = data
                }
                r = .failure(Fel.natverk(error.localizedDescription))
            }
        } else if resultat == nil {
            r = .failure(Fel.natverk("ingen fil kom"))
        }
        las.unlock()
        k?.resume(with: r)
    }
}
