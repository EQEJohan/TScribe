import AVFoundation

/// Skriver ljudbuffertar till en fragmenterad QuickTime-fil, `inspelning.mov`, som tål krasch (3.2).
/// En krasch förlorar högst det senaste fragmentet: 5 sekunder, 1 sekund i början.
///
/// `skriv` och `stang` får anropas från vilken tråd som helst; allt arbete görs på en egen kö.
public final class Filskrivare: @unchecked Sendable {
    public enum Fel: Error { case kanInteLaggaTillLjud, ingetLjud }

    public let fil: URL
    private let skrivare: AVAssetWriter
    private let ingang: AVAssetWriterInput
    private let ko = DispatchQueue(label: "se.eqe.tscribe.filskrivare")
    private var startad = false
    private var stangd = false
    private var forsta = CMTime.invalid
    private var slut = CMTime.invalid
    private var tappade = 0

    public init(mapp: URL) throws {
        fil = mapp.appendingPathComponent(Inspelningsmapp.inspelning)
        skrivare = try AVAssetWriter(outputURL: fil, fileType: .mov)
        skrivare.initialMovieFragmentInterval = CMTime(seconds: 1, preferredTimescale: 600)
        skrivare.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = kAudioChannelLayoutTag_Stereo
        ingang = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 96_000,
            AVChannelLayoutKey: Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size),
        ])
        ingang.expectsMediaDataInRealTime = true
        guard skrivare.canAdd(ingang) else { throw Fel.kanInteLaggaTillLjud }
        skrivare.add(ingang)
        guard skrivare.startWriting() else { throw skrivare.error ?? Fel.kanInteLaggaTillLjud }
    }

    /// Skriven längd i sekunder, från första buffertens början till senaste buffertens slut.
    public var langd: Double {
        ko.sync { startad && slut.isValid ? (slut - forsta).seconds : 0 }
    }

    /// Antal buffertar som inte kunde skrivas (skrivaren var inte redo eller hade fallerat).
    public var tappadeBuffertar: Int { ko.sync { tappade } }

    /// Skrivarens fel, om den har fallerat (till exempel för att disken är full).
    public var fel: Error? { ko.sync { skrivare.status == .failed ? skrivare.error : nil } }

    /// Lägger till en buffert. Tidslinjen följer buffertarnas egna tidsstämplar (2.4).
    public func skriv(_ buffert: CMSampleBuffer) {
        ko.sync {
            guard !stangd, skrivare.status == .writing else { tappade += 1; return }
            let pts = CMSampleBufferGetPresentationTimeStamp(buffert)
            if !startad {
                skrivare.startSession(atSourceTime: pts)
                forsta = pts
                startad = true
            }
            guard ingang.isReadyForMoreMediaData, ingang.append(buffert) else { tappade += 1; return }
            slut = pts + Self.langd(buffert)
        }
    }

    /// Stänger filen ordentligt (3.3 punkt 1). Kom ingen buffert alls tas filen bort och `ingetLjud` kastas.
    public func stang() async throws {
        let (ska, harLjud): (Bool, Bool) = ko.sync {
            if stangd { return (false, startad) }
            stangd = true
            return (true, startad)
        }
        guard ska else { return }
        guard harLjud else {
            skrivare.cancelWriting()
            try? FileManager.default.removeItem(at: fil)
            throw Fel.ingetLjud
        }
        ingang.markAsFinished()
        await skrivare.finishWriting()
        if skrivare.status == .failed, let e = skrivare.error { throw e }
    }

    static func langd(_ b: CMSampleBuffer) -> CMTime {
        let d = CMSampleBufferGetDuration(b)
        if d.isValid, d.seconds > 0 { return d }
        if let f = CMSampleBufferGetFormatDescription(b),
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(f)?.pointee, asbd.mSampleRate > 0 {
            return CMTime(value: CMTimeValue(CMSampleBufferGetNumSamples(b)), timescale: CMTimeScale(asbd.mSampleRate))
        }
        return .zero
    }
}
