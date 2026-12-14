import AVFoundation

/// Omvandling till det whisper.cpp vill ha: WAV, 16 kHz, mono, 16 bitars heltal (avsnitt 5).
/// Görs i appen med AVFoundation, direkt från ljud.m4a (eller inspelning.mov om ompackningen misslyckades).
public enum Omvandlare {
    public enum Fel: Error { case ingetLjudspar, lasningMisslyckades(String) }

    /// Formatet för ljud-16k.wav.
    public static let utformat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                               channels: 1, interleaved: true)!

    /// Skriver `ut` (normalt `<mapp>/ljud-16k.wav`) från `kalla`. Ger längden i sekunder.
    /// Vid fel tas en halvfärdig fil bort.
    @discardableResult
    public static func omvandla(_ kalla: URL, till ut: URL) async throws -> Double {
        do { return try await skriv(kalla, till: ut) } catch {
            try? FileManager.default.removeItem(at: ut)
            throw error
        }
    }

    private static func skriv(_ kalla: URL, till ut: URL) async throws -> Double {
        let tillgang = AVURLAsset(url: kalla)
        let spar = try await tillgang.loadTracks(withMediaType: .audio)
        guard !spar.isEmpty else { throw Fel.ingetLjudspar }
        let lasare = try AVAssetReader(asset: tillgang)
        let utdata = AVAssetReaderAudioMixOutput(audioTracks: spar, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        lasare.add(utdata)
        guard lasare.startReading() else {
            throw Fel.lasningMisslyckades(lasare.error.map { "\($0)" } ?? "startReading")
        }
        try? FileManager.default.removeItem(at: ut)
        let fil = try AVAudioFile(forWriting: ut, settings: utformat.settings,
                                  commonFormat: .pcmFormatInt16, interleaved: true)
        var ramar: AVAudioFramePosition = 0
        while let b = utdata.copyNextSampleBuffer() {
            let n = CMSampleBufferGetNumSamples(b)
            guard n > 0, let block = CMSampleBufferGetDataBuffer(b) else { continue }
            let pcm = AVAudioPCMBuffer(pcmFormat: utformat, frameCapacity: AVAudioFrameCount(n))!
            pcm.frameLength = AVAudioFrameCount(n)
            let s = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n * 2,
                                               destination: pcm.int16ChannelData![0])
            guard s == kCMBlockBufferNoErr else { throw Fel.lasningMisslyckades("CMBlockBufferCopyDataBytes \(s)") }
            try fil.write(from: pcm)
            ramar += AVAudioFramePosition(n)
        }
        if lasare.status == .failed {
            throw Fel.lasningMisslyckades(lasare.error.map { "\($0)" } ?? "okänt")
        }
        return Double(ramar) / 16_000
    }
}
