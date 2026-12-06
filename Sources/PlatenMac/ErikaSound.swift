import AVFoundation
import AudioToolbox

/// Source recordings and attribution are bundled unchanged from the supplied archive.
enum ErikaSoundKind: String, CaseIterable {
    case strike, space, back, carriageReturn, bell
    var filenames: [String] {
        switch self {
        case .strike: return (2...14).map { String(format:"strike%02d",$0) }
        case .space: return (1...4).map { String(format:"space%02d",$0) }
        case .back: return (1...3).map { String(format:"back%02d",$0) }
        case .carriageReturn: return ["return01","return02"]
        case .bell: return ["bell"]
        }
    }
    var cue: TypewriterCue {
        switch self { case .carriageReturn: return .enter; case .bell: return .bell; default: return .key }
    }
}
struct ErikaSampleRotation {
    private var positions: [ErikaSoundKind:Int] = [:]
    mutating func next(_ kind: ErikaSoundKind) -> String {
        let files = kind.filenames
        let index = positions[kind,default:0] % files.count
        positions[kind] = (index + 1) % files.count
        return files[index]
    }
}
enum ErikaResources {
    static func url(_ filename: String, extension ext: String = "wav") -> URL? {
        // SwiftPM .process may flatten the resource directory.
        AppResources.bundle.url(forResource:filename,withExtension:ext,subdirectory:"Erika") ?? AppResources.bundle.url(forResource:filename,withExtension:ext)
    }
    static var credits: String {
        guard let url = url("CREDITS",extension:"txt"), let value = try? String(contentsOf:url,encoding:.utf8) else { return "" }
        return value
    }
    /// Called on the audio queue during preparation, never in the text callback.
    static func loadBuffers(processed: Bool = true) throws -> [String:AVAudioPCMBuffer] {
        var buffers: [String:AVAudioPCMBuffer] = [:]
        for name in ErikaSoundKind.allCases.flatMap(\.filenames) {
            guard let url = url(name) else { throw CocoaError(.fileNoSuchFile,userInfo:[NSFilePathErrorKey:name+".wav"]) }
            let file = try AVAudioFile(forReading:url,commonFormat:.pcmFormatFloat32,interleaved:false)
            guard file.processingFormat.channelCount == 1, file.processingFormat.sampleRate == TypewriterSynthesis.sampleRate,
                  let buffer = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:AVAudioFrameCount(file.length)) else {
                throw CocoaError(.fileReadCorruptFile,userInfo:[NSFilePathErrorKey:url.path])
            }
            try file.read(into:buffer)
            if processed {
                let samples = Array(UnsafeBufferPointer(start:buffer.floatChannelData![0],count:Int(buffer.frameLength)))
                let conditioned = MechanicalAudioConditioning.samples(samples,kind:ErikaSoundKind.allCases.first { $0.filenames.contains(name) }!)
                conditioned.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from:$0.baseAddress!,count:conditioned.count) }
            }
            buffers[name] = buffer
        }
        return buffers
    }
}

/// Avoid constructing a player when the system audio component service is unavailable.
enum TypewriterAudioAvailability {
    static var playerAvailable: Bool {
        var description = AudioComponentDescription(componentType:kAudioUnitType_Generator,componentSubType:kAudioUnitSubType_ScheduledSoundPlayer,componentManufacturer:kAudioUnitManufacturer_Apple,componentFlags:0,componentFlagsMask:0)
        return AudioComponentFindNext(nil,&description) != nil
    }
}

/// Attenuation only: keep the original recordings on disk; prepare quiet, zero-edged PCM in memory.
enum MechanicalAudioConditioning {
    static let outputHeadroom: Float = 0.7
    static func samples(_ input: [Float], kind: ErikaSoundKind) -> [Float] {
        guard !input.isEmpty else { return [] }
        let mean = input.reduce(0.0) { $0 + Double($1) } / Double(input.count)
        let centered = input.map { Double($0)-mean }
        let peak = centered.map(abs).max() ?? 0
        let rms = sqrt(centered.reduce(0) { $0+$1*$1 }/Double(input.count))
        let targetRMS = kind == .bell ? 0.035 : 0.03
        let gain = min(1,min(0.5/max(peak,0.000001),targetRMS/max(rms,0.000001)))
        let attack = Int(TypewriterSynthesis.sampleRate*0.002)
        let release = Int(TypewriterSynthesis.sampleRate*0.006)
        return centered.enumerated().map { index,value in
            let a = min(1,Double(index)/Double(attack))
            let r = min(1,Double(input.count-1-index)/Double(release))
            // Smooth half-cosine avoids a step at the buffer boundary.
            let edge = (0.5-0.5*cos(.pi*a))*(0.5-0.5*cos(.pi*r))
            return Float(value*gain*edge)
        }
    }
}
/// Bounded voices without stealing a still-sounding buffer. Overload drops audio, never text.
struct TypewriterVoicePool {
    private var available = [UInt64](repeating:0,count:16)
    mutating func reserve(cue: TypewriterCue, now: UInt64, duration: Double, holdsUntilCompletion: Bool = false) -> Int? {
        let range = cue == .key ? 0..<12 : cue == .enter ? 12..<14 : 14..<16
        guard let index = range.first(where:{ available[$0] <= now }) else { return nil }
        available[index] = holdsUntilCompletion ? UInt64.max : now + UInt64(max(0,duration)*1_000_000_000) + 2_000_000
        return index
    }
    mutating func release(_ index: Int) { if available.indices.contains(index) { available[index] = 0 } }
    mutating func reset() { available = [UInt64](repeating:0,count:16) }
}
