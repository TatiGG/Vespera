import AVFoundation

/// Offline analysis of the exact prepared buffers, without claiming device playback.
enum SoundQualityProof {
    struct Levels: Codable {
        let peak: Double
        let rms: Double
        let mean: Double
        let first: Float
        let last: Float
        let clippedSamples: Int
        init(_ samples: [Float]) {
            peak = samples.map { Double(abs($0)) }.max() ?? 0
            rms = sqrt(samples.reduce(0) { $0+Double($1)*Double($1) }/Double(max(1,samples.count)))
            mean = samples.reduce(0) { $0+Double($1) }/Double(max(1,samples.count))
            first = samples.first ?? 0; last = samples.last ?? 0
            clippedSamples = samples.filter { abs($0) >= 1 }.count
        }
    }
    struct FileCheck: Codable {
        let file: String
        let usedForPlayback: Bool
        let raw: Levels
        let prepared: Levels
    }
    struct Report: Codable {
        let verification = "Offline decoded PCM and arithmetic mixing; not audible device playback"
        let files: [FileCheck]
        let rawFortyEventsPerSecond: Levels
        let preparedFortyEventsPerSecond: Levels
        let headroom: Float
    }
    static func array(_ buffer: AVAudioPCMBuffer) -> [Float] {
        Array(UnsafeBufferPointer(start:buffer.floatChannelData![0],count:Int(buffer.frameLength)))
    }
    static func write(to directory: URL) throws {
        let raw = try ErikaResources.loadBuffers(processed:false)
        let prepared = try ErikaResources.loadBuffers()
        var checks: [FileCheck] = []
        for kind in ErikaSoundKind.allCases {
            for name in kind.filenames {
                checks.append(FileCheck(file:name+".wav",usedForPlayback:kind != .carriageReturn,raw:Levels(array(raw[name]!)),prepared:Levels(array(prepared[name]!))))
            }
        }
        let count = Int(TypewriterSynthesis.sampleRate*4)
        var before = [Float](repeating:0,count:count), after = before
        var rotation = ErikaSampleRotation()
        for event in 0..<120 {
            let kind: ErikaSoundKind = event % 9 == 0 ? .back : event % 6 == 0 ? .space : .strike
            let name = rotation.next(kind), offset = event*1103
            let a = array(raw[name]!), b = array(prepared[name]!)
            for i in a.indices {
                before[offset+i] += a[i]
                after[offset+i] += b[i]*MechanicalAudioConditioning.outputHeadroom
            }
        }
        let report = Report(files:checks,rawFortyEventsPerSecond:Levels(before),preparedFortyEventsPerSecond:Levels(after),headroom:MechanicalAudioConditioning.outputHeadroom)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        try encoder.encode(report).write(to:directory.appendingPathComponent("AUDIO-QUALITY.json"))
        try TypewriterSynthesis.waveData(after).write(to:directory.appendingPathComponent("fast-typing-40cps.wav"))
        for kind in [ErikaSoundKind.strike,.space,.back,.bell] {
            var demo: [Float] = []
            for name in kind.filenames {
                demo += array(prepared[name]!).map { $0*MechanicalAudioConditioning.outputHeadroom }
                demo += [Float](repeating:0,count:4410)
            }
            try TypewriterSynthesis.waveData(demo).write(to:directory.appendingPathComponent("classic-\(kind.rawValue)-demo.wav"))
        }
        let glide = TypewriterSynthesis.returnSamples(profile:.erika,style:.glide).map { $0*MechanicalAudioConditioning.outputHeadroom }
        try TypewriterSynthesis.waveData(glide).write(to:directory.appendingPathComponent("soft-glide.wav"))
    }
}
