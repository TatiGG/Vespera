import AVFoundation

/// Bounded polyphony; synthesis and device setup never run in the text input callback.
final class AVTypewriterOutput: TypewriterSoundOutput, AtmosphericSoundOutput {
    var onError: (@MainActor (String) -> Void)?
    var onReady: (@MainActor () -> Void)?
    private let queue = DispatchQueue(label: "PlatenMac.typewriter-audio", qos: .userInteractive)
    private let lock = NSLock()
    private var generation = 0
    private var ambientGeneration = 0
    private var ambientNode: AVAudioPlayerNode?
    private var liveAmbient: AVAudioPlayerNode?
    private var ambientBuffer: AVAudioPCMBuffer?
    private var ambientPreparing = false
    private var ambientRequest: (token: Int, gain: Float)?
    private var liveMixer: AVAudioMixerNode?
    private var engine: AVAudioEngine?
    private var nodes: [AVAudioPlayerNode] = []
    private var cache: [String: AVAudioPCMBuffer] = [:]
    private var variant = 0
    private var voices = TypewriterVoicePool()
    private var erikaBuffers: [String:AVAudioPCMBuffer] = [:]
    private var erikaRotation = ErikaSampleRotation()
    private var failed = false
    func prepare() {
        queue.async { self.failed = false; _ = self.ensureStarted() }
    }
    func stopAll() {
        lock.lock()
        generation += 1
        ambientGeneration += 1
        liveAmbient?.volume = 0
        liveMixer?.outputVolume = 0 // Mute immediately, including an already sounding bell.
        lock.unlock()
        queue.async { self.nodes.forEach { $0.stop() }; self.voices.reset(); self.ambientNode?.stop(); self.ambientRequest = nil }
    }
    func setAtmosphere(enabled: Bool, volume: Float) {
        let gain = volume.isFinite ? min(1,max(0,volume)) : 0
        lock.lock()
        ambientGeneration += 1
        let token = ambientGeneration
        liveAmbient?.volume = enabled ? gain : 0
        lock.unlock()
        queue.async {
            self.lock.lock(); let valid = token == self.ambientGeneration; self.lock.unlock()
            guard valid else { return }
            guard enabled, gain > 0 else { self.ambientRequest = nil; self.ambientNode?.stop(); return }
            self.ambientRequest = (token,gain)
            guard self.ensureStarted() else { return }
            if self.ambientBuffer == nil {
                self.prepareAmbientBuffer()
                return
            }
            self.startRequestedAtmosphere()
        }
    }
    private func prepareAmbientBuffer() {
        guard !ambientPreparing else { return }
        ambientPreparing = true
        // Synthesis never blocks the queue that schedules typing sounds.
        DispatchQueue.global(qos:.utility).async {
            let samples = AtmosphericSynthesis.samples()
            let format = AVAudioFormat(standardFormatWithSampleRate:TypewriterSynthesis.sampleRate,channels:1)!
            let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(samples.count))!
            buffer.frameLength = buffer.frameCapacity
            samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from:$0.baseAddress!,count:samples.count) }
            self.queue.async {
                self.ambientBuffer = buffer
                self.ambientPreparing = false
                self.startRequestedAtmosphere()
            }
        }
    }
    private func startRequestedAtmosphere() {
        guard let request = ambientRequest, let buffer = ambientBuffer, ensureStarted(), let node = ambientNode, let engine else { return }
        lock.lock()
        guard request.token == ambientGeneration else { lock.unlock(); return }
        engine.mainMixerNode.outputVolume = 1
        node.volume = request.gain
        lock.unlock()
        if !node.isPlaying {
            node.stop()
            node.scheduleBuffer(buffer,at:nil,options:.loops,completionHandler:nil)
            // A newer mute has already silenced the live nodes and invalidated this start.
            lock.lock()
            let valid = request.token == ambientGeneration
            lock.unlock()
            if valid { node.play() } else { node.stop() }
        }
    }

    func play(_ cue: TypewriterCue, profile: TypewriterProfile, gain: Float) {
        schedule(cue,profile:profile,gain:gain,returnStyle:.machine)
    }
    func playReturn(style: CarriageReturnStyle, profile: TypewriterProfile, gain: Float) {
        guard style != .silent else { return }
        schedule(.enter,profile:profile,gain:gain,returnStyle:style)
    }
    func playMechanical(_ kind: ErikaSoundKind, gain: Float) {
        schedule(kind.cue,profile:.erika,gain:gain,returnStyle:.machine,mechanical:kind)
    }
    private func schedule(_ cue: TypewriterCue, profile: TypewriterProfile, gain: Float, returnStyle: CarriageReturnStyle, mechanical: ErikaSoundKind? = nil) {
        lock.lock(); let token = generation; lock.unlock()
        let timestamp = DispatchTime.now().uptimeNanoseconds
        queue.async {
            guard DispatchTime.now().uptimeNanoseconds - timestamp < 100_000_000, self.ensureStarted() else { return }
            self.lock.lock()
            let valid = token == self.generation
            self.lock.unlock()
            guard valid, let engine = self.engine, engine.isRunning else { return }
            let variant = cue == .key ? self.variant % 4 : 0
            self.variant += 1
            let prepared: AVAudioPCMBuffer?
            if let mechanical { prepared = self.erikaBuffers[self.erikaRotation.next(mechanical)] }
            else { prepared = self.cache[Self.cacheKey(profile, cue, variant, returnStyle)] }
            guard let buffer = prepared else { return }
            let duration = Double(buffer.frameLength)/buffer.format.sampleRate
            guard let index = self.voices.reserve(cue:cue,now:DispatchTime.now().uptimeNanoseconds,duration:duration,holdsUntilCompletion:true) else { return }
            let node = self.nodes[index]
            node.stop()
            node.volume = gain * MechanicalAudioConditioning.outputHeadroom
            // Keep AV node operations outside the lock used by the text-input thread.
            self.lock.lock()
            guard token == self.generation, DispatchTime.now().uptimeNanoseconds - timestamp < 100_000_000 else { self.lock.unlock(); self.voices.release(index); return }
            engine.mainMixerNode.outputVolume = 1
            self.lock.unlock()
            node.scheduleBuffer(buffer,completionCallbackType:.dataPlayedBack) { [weak self] _ in
                guard let self else { return }
                self.queue.async {
                    self.lock.lock(); let valid = token == self.generation; self.lock.unlock()
                    if valid { self.voices.release(index) }
                }
            }
            node.play()
        }
    }
    private static func cacheKey(_ profile: TypewriterProfile, _ cue: TypewriterCue, _ variant: Int, _ style: CarriageReturnStyle = .machine) -> String { "\(profile.rawValue).\(cue.rawValue).\(variant).\(cue == .enter ? style.rawValue : "machine")" }
    private func ensureStarted() -> Bool {
        if failed { return false }
        if let engine, engine.isRunning { return true }
        do {
            guard TypewriterAudioAvailability.playerAvailable else {
                throw NSError(domain:"Vespera.Audio",code:1,userInfo:[NSLocalizedDescriptionKey:Localizer.text("Системный компонент воспроизведения недоступен",language:Localizer.activeLanguage)])
            }
            let engine = self.engine ?? AVAudioEngine()
            if self.engine == nil {
                let format = AVAudioFormat(standardFormatWithSampleRate: TypewriterSynthesis.sampleRate, channels: 1)!
                for _ in 0..<16 {
                    let node = AVAudioPlayerNode()
                    engine.attach(node)
                    engine.connect(node, to: engine.mainMixerNode, format: format)
                    nodes.append(node)
                }
                let ambient = AVAudioPlayerNode()
                engine.attach(ambient)
                engine.connect(ambient,to:engine.mainMixerNode,format:format)
                ambient.volume = 0
                ambientNode = ambient
                lock.lock(); liveAmbient = ambient; lock.unlock()
                let glide = TypewriterSynthesis.returnSamples(profile:.erika,style:.glide)
                let returnBuffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(glide.count))!
                returnBuffer.frameLength = returnBuffer.frameCapacity
                glide.withUnsafeBufferPointer { returnBuffer.floatChannelData![0].update(from:$0.baseAddress!,count:glide.count) }
                cache[Self.cacheKey(.erika,.enter,0,.glide)] = returnBuffer
                erikaBuffers = try ErikaResources.loadBuffers()
                self.engine = engine
                engine.mainMixerNode.outputVolume = 0
                lock.lock(); liveMixer = engine.mainMixerNode; lock.unlock()
            }
            engine.prepare()
            try engine.start()
            DispatchQueue.main.async { self.onReady?() }
            return true
        } catch {
            failed = true
            DispatchQueue.main.async { self.onError?("Аудиовыход недоступен: \(error.localizedDescription)") }
            return false
        }
    }
    deinit { engine?.stop() }
}
