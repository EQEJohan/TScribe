import CoreMedia
import ScreenCaptureKit
import TScribeKarna

/// Fångst med ScreenCaptureKit (2.4): allt ljud från en app, bilden så liten och gles som möjligt.
final class SkarmfangstLjud: NSObject, Ljudfangst, SCStreamOutput, SCStreamDelegate {
    private var strom: SCStream?
    private let ljudko = DispatchQueue(label: "se.eqe.tscribe.ljud", qos: .userInitiated)
    private let bildko = DispatchQueue(label: "se.eqe.tscribe.bild", qos: .utility)
    private var vidLjud: ((CMSampleBuffer) -> Void)?
    private var vidAvbrott: ((Error?) -> Void)?

    func starta(paketID: String,
                vidLjud: @escaping (CMSampleBuffer) -> Void,
                vidAvbrott: @escaping (Error?) -> Void) async throws {
        // 1. Hämta det som går att fånga. Kastar fel om behörigheten saknas.
        let innehall: SCShareableContent
        do {
            innehall = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        } catch {
            Logg.skriv("SCShareableContent kastade: \(error)")
            throw Fangstfel.behorighetSaknas
        }
        // 2. Hitta appen.
        guard let app = innehall.applications.first(where: { $0.bundleIdentifier == paketID }),
              let skarm = innehall.displays.first
        else { throw Fangstfel.appenArInteIgang }

        // 3. Filter: bara den appen.
        let filter = SCContentFilter(display: skarm, including: [app], exceptingWindows: [])

        // 4. Inställningar: ljud på, bilden så liten och gles som möjligt.
        let inst = SCStreamConfiguration()
        inst.capturesAudio = true
        inst.sampleRate = 48_000
        inst.channelCount = 2
        inst.excludesCurrentProcessAudio = true
        inst.width = 2
        inst.height = 2
        inst.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        inst.queueDepth = 3

        self.vidLjud = vidLjud
        self.vidAvbrott = vidAvbrott

        // 5. Ström med ljudutgång på egen kö. En bildutgång som kastar bilderna läggs också till,
        // så att strömmen inte klagar på att bilder saknar mottagare (se Avvikelser, steg 3).
        let strom = SCStream(filter: filter, configuration: inst, delegate: self)
        try strom.addStreamOutput(self, type: .audio, sampleHandlerQueue: ljudko)
        try strom.addStreamOutput(self, type: .screen, sampleHandlerQueue: bildko)
        try await strom.startCapture()
        self.strom = strom
        Logg.skriv("Fångst startad: \(paketID) (pid \(app.processID))")
    }

    func stoppa() async {
        guard let strom else { return }
        self.strom = nil
        do { try await strom.stopCapture() } catch { Logg.skriv("stopCapture: \(error)") }
        Logg.skriv("Fångst stoppad")
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid else { return }
        vidLjud?(sampleBuffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Logg.skriv("Strömmen stoppades av systemet: \(error)")
        strom = nil
        vidAvbrott?(error)
    }
}
