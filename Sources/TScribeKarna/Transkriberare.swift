import Foundation

/// Kör whisper-cli med Process (6.3). stdout kastas; stderr skrivs till en logg och läses rad för rad
/// för förloppet. Lyckat = avslutskod 0 och båda utfilerna finns och transkript.txt är inte tom.
public final class Transkriberare: @unchecked Sendable {
    public enum Fel: Error, Equatable {
        case avbruten
        case misslyckades(avslutskod: Int32, orsak: String)
        case kunde(inteStarta: String)
    }

    public let anrop: WhisperAnrop
    public let logg: URL
    private let vidForlopp: @Sendable (Int) -> Void
    private let las = NSLock()
    private var process: Process?
    private var avbrytBegart = false

    public init(anrop: WhisperAnrop, logg: URL, vidForlopp: @escaping @Sendable (Int) -> Void = { _ in }) {
        self.anrop = anrop
        self.logg = logg
        self.vidForlopp = vidForlopp
    }

    /// Loggfilens namn: `whisper-<datum>_<tid>.log` (6.3).
    public static func loggnamn(_ tid: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "sv_SE_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH.mm.ss"
        return "whisper-\(f.string(from: tid)).log"
    }

    public func kor() async throws {
        try? FileManager.default.createDirectory(at: logg.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: logg.path, contents: nil)
        let loggfil = try FileHandle(forWritingTo: logg)
        loggfil.write(Data("\(anrop.program.path) \(anrop.argument.joined(separator: " "))\n\n".utf8))

        let p = Process()
        p.executableURL = anrop.program
        p.arguments = anrop.argument
        p.standardOutput = FileHandle.nullDevice
        let fel = Pipe()
        p.standardError = fel
        p.qualityOfService = .userInitiated

        final class Radlasare: @unchecked Sendable { var rest = Data(); var sista = [String]() }
        let lasare = Radlasare()
        let forlopp = vidForlopp
        fel.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            guard !d.isEmpty else { return }
            loggfil.write(d)
            lasare.rest.append(d)
            while let i = lasare.rest.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
                let rad = String(decoding: lasare.rest[lasare.rest.startIndex..<i], as: UTF8.self)
                lasare.rest.removeSubrange(lasare.rest.startIndex...i)
                if let procent = WhisperAnrop.forlopp(rad) { forlopp(procent) }
                if !rad.isEmpty { lasare.sista.append(rad); if lasare.sista.count > 5 { lasare.sista.removeFirst() } }
            }
        }

        let kod: Int32 = try await withCheckedThrowingContinuation { (k: CheckedContinuation<Int32, Error>) in
            p.terminationHandler = { k.resume(returning: $0.terminationStatus) }
            las.lock()
            if avbrytBegart { las.unlock(); k.resume(throwing: Fel.avbruten); return }
            do { try p.run() } catch {
                las.unlock()
                p.terminationHandler = nil
                k.resume(throwing: Fel.kunde(inteStarta: "\(error)"))
                return
            }
            process = p
            las.unlock()
        }
        fel.fileHandleForReading.readabilityHandler = nil
        if let mer = try? fel.fileHandleForReading.readToEnd() { loggfil.write(mer) }
        try? loggfil.close()

        let avbrutet = las.withLock { () -> Bool in process = nil; return avbrytBegart }
        if avbrutet {
            taBortUtfiler()
            throw Fel.avbruten
        }
        let txt = (try? FileManager.default.attributesOfItem(atPath: anrop.textfil.path)[.size] as? NSNumber)?.intValue ?? 0
        guard kod == 0, txt > 0, FileManager.default.fileExists(atPath: anrop.srtfil.path) else {
            taBortUtfiler()
            throw Fel.misslyckades(avslutskod: kod, orsak: lasare.sista.last ?? "")
        }
    }

    /// Avbryt = process.terminate(). Halvfärdiga utfiler tas bort.
    public func avbryt() {
        las.lock()
        avbrytBegart = true
        let p = process
        las.unlock()
        p?.terminate()
    }

    private func taBortUtfiler() {
        try? FileManager.default.removeItem(at: anrop.textfil)
        try? FileManager.default.removeItem(at: anrop.srtfil)
    }
}
