import AVFoundation

/// Tystnadsvakten (2.5): om ingen buffert har haft en nivå över −60 dBFS under 20 sekunder
/// slår vakten till. Inspelningen fortsätter. Tiden räknas på buffertarnas egna tidsstämplar.
public struct Tystnadsvakt: Sendable {
    public static let grans: Double = -60
    public static let tid: Double = 20

    private var senastHord: Double?
    private var forsta: Double?
    /// Sant medan det har varit tyst i minst 20 sekunder. Blir falskt igen när ljud kommer.
    public private(set) var tyst = false
    /// Sant från första gången vakten slog till under inspelningen (för notisen, en per inspelning).
    public private(set) var harSlagitTill = false

    public init() {}

    /// Tar emot en buffert med nivån `niva` (dBFS) som börjar vid `tid` sekunder och varar `langd` sekunder.
    /// Ger sant första gången vakten slår till.
    @discardableResult
    public mutating func buffert(tid: Double, langd: Double, niva: Double) -> Bool {
        let slut = tid + langd
        if forsta == nil { forsta = tid }
        if niva > Self.grans {
            senastHord = slut
            tyst = false
            return false
        }
        let tystSedan = senastHord ?? forsta!
        if slut - tystSedan >= Self.tid {
            tyst = true
            if !harSlagitTill { harSlagitTill = true; return true }
        }
        return false
    }

    /// Nivån i en ljudbuffert i dBFS (effektivvärde över alla kanaler). −∞ för helt tyst.
    public static func niva(_ b: CMSampleBuffer) -> Double {
        guard let f = CMSampleBufferGetFormatDescription(b),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(f)?.pointee else { return -.infinity }
        var storlek = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(b, bufferListSizeNeededOut: &storlek, bufferListOut: nil,
            bufferListSize: 0, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil)
        guard storlek > 0 else { return -.infinity }
        let minne = UnsafeMutableRawPointer.allocate(byteCount: storlek, alignment: 16)
        defer { minne.deallocate() }
        let lista = minne.bindMemory(to: AudioBufferList.self, capacity: 1)
        var block: CMBlockBuffer?
        let s = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(b, bufferListSizeNeededOut: nil, bufferListOut: lista,
            bufferListSize: storlek, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, blockBufferOut: &block)
        guard s == noErr else { return -.infinity }
        let flyttal = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        var summa = 0.0
        var antal = 0
        for buf in UnsafeMutableAudioBufferListPointer(lista) {
            guard let data = buf.mData else { continue }
            if flyttal && asbd.mBitsPerChannel == 32 {
                let n = Int(buf.mDataByteSize) / 4
                let p = data.bindMemory(to: Float.self, capacity: n)
                for i in 0..<n { summa += Double(p[i]) * Double(p[i]) }
                antal += n
            } else if !flyttal && asbd.mBitsPerChannel == 16 {
                let n = Int(buf.mDataByteSize) / 2
                let p = data.bindMemory(to: Int16.self, capacity: n)
                for i in 0..<n { let v = Double(p[i]) / 32768; summa += v * v }
                antal += n
            }
        }
        guard antal > 0, summa > 0 else { return -.infinity }
        return 20 * log10((summa / Double(antal)).squareRoot())
    }
}
