import AVFoundation

/// Verktyg för prov: läsa ett klipp som buffertar i fångstens format, och mäta en ljudfil.
public enum Ljudverktyg {
    /// Fångstens format: 48 kHz, två kanaler, 32 bitars flyttal, kanalerna var för sig (2.4).
    public static let fangstformat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000,
                                                   channels: 2, interleaved: false)!

    /// Läser hela filen och omvandlar den till fångstens format.
    public static func lasSomFangst(_ url: URL) throws -> AVAudioPCMBuffer {
        let fil = try AVAudioFile(forReading: url)
        let in_ = AVAudioPCMBuffer(pcmFormat: fil.processingFormat, frameCapacity: AVAudioFrameCount(fil.length))!
        try fil.read(into: in_)
        let omv = AVAudioConverter(from: fil.processingFormat, to: fangstformat)!
        if fil.processingFormat.channelCount == 1 { omv.channelMap = [0, 0] }
        let kapacitet = AVAudioFrameCount(Double(in_.frameLength) * 48_000 / fil.processingFormat.sampleRate) + 4096
        let ut = AVAudioPCMBuffer(pcmFormat: fangstformat, frameCapacity: kapacitet)!
        var given = false
        var fel: NSError?
        let status = omv.convert(to: ut, error: &fel) { _, s in
            if given { s.pointee = .endOfStream; return nil }
            given = true; s.pointee = .haveData; return in_
        }
        if status == .error { throw fel ?? NSError(domain: "Ljudverktyg", code: 1) }
        return ut
    }

    /// En bit av `pcm` som CMSampleBuffer med tidsstämpeln `tid`.
    public static func buffert(_ pcm: AVAudioPCMBuffer, fran start: AVAudioFramePosition, antal: AVAudioFrameCount,
                               tid: CMTime) throws -> CMSampleBuffer {
        let bit = AVAudioPCMBuffer(pcmFormat: pcm.format, frameCapacity: antal)!
        bit.frameLength = antal
        for k in 0..<Int(pcm.format.channelCount) {
            memcpy(bit.floatChannelData![k], pcm.floatChannelData![k] + Int(start), Int(antal) * MemoryLayout<Float>.size)
        }
        var beskr: CMAudioFormatDescription?
        var s = CMAudioFormatDescriptionCreate(allocator: nil, asbd: pcm.format.streamDescription, layoutSize: 0,
                                               layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                               formatDescriptionOut: &beskr)
        guard s == noErr, let beskr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(s)) }
        var tidinfo = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(pcm.format.sampleRate)),
                                         presentationTimeStamp: tid, decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        s = CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil,
                                 refcon: nil, formatDescription: beskr, sampleCount: CMItemCount(antal),
                                 sampleTimingEntryCount: 1, sampleTimingArray: &tidinfo, sampleSizeEntryCount: 0,
                                 sampleSizeArray: nil, sampleBufferOut: &sb)
        guard s == noErr, let sb else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(s)) }
        s = CMSampleBufferSetDataBufferFromAudioBufferList(sb, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
                                                           flags: 0, bufferList: bit.audioBufferList)
        guard s == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(s)) }
        return sb
    }

    public struct Matning: Sendable { public let langd: Double; public let effektivDB: Double; public let lastaSekunder: Double }

    /// Läser hela ljudspåret med AVAssetReader. Kastar om filen inte går att läsa till slut.
    /// `langd` är tillgångens längd, `lastaSekunder` hur mycket ljud som faktiskt gick att läsa.
    public static func mat(_ url: URL) async throws -> Matning {
        let tillgang = AVURLAsset(url: url)
        let langd = try await tillgang.load(.duration).seconds
        let spar = try await tillgang.loadTracks(withMediaType: .audio)
        guard !spar.isEmpty else { throw NSError(domain: "Ljudverktyg", code: 2, userInfo: [NSLocalizedDescriptionKey: "inget ljudspår"]) }
        let lasare = try AVAssetReader(asset: tillgang)
        let ut = AVAssetReaderAudioMixOutput(audioTracks: spar, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        lasare.add(ut)
        guard lasare.startReading() else { throw lasare.error ?? NSError(domain: "Ljudverktyg", code: 3) }
        var summa = 0.0, antal = 0
        while let b = ut.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(b) else { continue }
            var langdB = 0
            var pek: UnsafeMutablePointer<CChar>?
            CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &langdB, dataPointerOut: &pek)
            guard let pek else { continue }
            let n = langdB / MemoryLayout<Float>.size
            pek.withMemoryRebound(to: Float.self, capacity: n) { f in
                for i in 0..<n { summa += Double(f[i]) * Double(f[i]) }
            }
            antal += n
        }
        if lasare.status == .failed { throw lasare.error ?? NSError(domain: "Ljudverktyg", code: 4) }
        let rms = antal > 0 ? (summa / Double(antal)).squareRoot() : 0
        return Matning(langd: langd, effektivDB: rms > 0 ? 20 * log10(rms) : -.infinity,
                       lastaSekunder: Double(antal) / 16_000)
    }
}
