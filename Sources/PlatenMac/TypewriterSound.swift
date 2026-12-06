import Foundation
import Combine

enum TypewriterProfile: String, Codable, CaseIterable, Identifiable {
    case classic, soft, gothic, office, erika
    var id: String { rawValue }
    var title: String {
        switch self { case .classic: return "Синтез: классическая"; case .soft: return "Синтез: тихая портативная"; case .gothic: return "Синтез: готическая"; case .office: return "Синтез: звонкая конторская"; case .erika: return "Классический" }
    }
}
enum CarriageReturnStyle: String, Codable, CaseIterable, Identifiable {
    case machine, ratchet, glide, resonant, knock, bellReturn, silent
    var id: String { rawValue }
    var title: String {
        switch self {
        case .machine: return "Как у выбранной машинки"
        case .ratchet: return "Трещотка и удар"
        case .glide: return "Мягкое скольжение"
        case .resonant: return "Звонкий возврат"
        case .knock: return "Короткий стук"
        case .bellReturn: return "Звонок и возврат"
        case .silent: return "Без звука"
        }
    }
}
enum TypewriterCue: String, CaseIterable { case key, enter, bell }
enum TypewriterEditAction: Equatable { case key, space, enter, deletion }
struct SoundLinePosition: Equatable {
    let startUTF16: Int
    let remaining: Double
    let warningWidth: Double
    var characterWidth: Double? = nil
    func threshold(_ characters: Int) -> Self {
        guard let width = characterWidth else { return self }
        return Self(startUTF16:startUTF16,remaining:remaining,warningWidth:width * Double(characters),characterWidth:width)
    }
    var nearEnd: Bool { remaining <= warningWidth }
}
struct TypewriterEditEvent {
    let action: TypewriterEditAction
    let documentID: UUID
    let line: SoundLinePosition?
}
struct TypewriterSoundSettings: Codable, Equatable {
    var enabled = true
    var profile: TypewriterProfile = .erika
    var masterVolume: Double = 0.5
    var keyVolume: Double = 0.5
    var enterVolume: Double = 0.6
    var bellVolume: Double = 0.5
    var bellEnabled = true
    var returnStyle: CarriageReturnStyle = .glide
    var bellCharacters = 8
    init() {}
    private enum CodingKeys: String, CodingKey { case enabled, profile, masterVolume, keyVolume, enterVolume, bellVolume, bellEnabled, returnStyle, bellCharacters }
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy:CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self,forKey:.enabled) ?? enabled
        profile = (try? c.decode(TypewriterProfile.self,forKey:.profile)) ?? profile
        masterVolume = try c.decodeIfPresent(Double.self,forKey:.masterVolume) ?? masterVolume
        keyVolume = try c.decodeIfPresent(Double.self,forKey:.keyVolume) ?? keyVolume
        enterVolume = try c.decodeIfPresent(Double.self,forKey:.enterVolume) ?? enterVolume
        bellVolume = try c.decodeIfPresent(Double.self,forKey:.bellVolume) ?? bellVolume
        bellEnabled = try c.decodeIfPresent(Bool.self,forKey:.bellEnabled) ?? bellEnabled
        returnStyle = (try? c.decode(CarriageReturnStyle.self,forKey:.returnStyle)) ?? .glide
        bellCharacters = try c.decodeIfPresent(Int.self,forKey:.bellCharacters) ?? bellCharacters
    }
    func validated() -> Self {
        var value = self
        func clamp(_ number: Double, fallback: Double) -> Double { number.isFinite ? min(1, max(0, number)) : fallback }
        value.profile = .erika
        value.returnStyle = .glide
        value.bellCharacters = min(30,max(1,bellCharacters))
        value.masterVolume = clamp(masterVolume, fallback: 0.5)
        value.keyVolume = clamp(keyVolume, fallback: 0.5)
        value.enterVolume = clamp(enterVolume, fallback: 0.6)
        value.bellVolume = clamp(bellVolume, fallback: 0.5)
        return value
    }
    func gain(for cue: TypewriterCue) -> Float {
        guard enabled, cue != .bell || bellEnabled else { return 0 }
        let level: Double
        switch cue { case .key: level = keyVolume; case .enter: level = enterVolume; case .bell: level = bellVolume }
        return Float(masterVolume * level)
    }
}
struct TypewriterBellGate {
    private var document: UUID?
    private var rungLine: Int?
    mutating func reset() { document = nil; rungLine = nil }
    mutating func shouldRing(_ event: TypewriterEditEvent) -> Bool {
        if document != event.documentID { reset(); document = event.documentID }
        guard event.action != .enter, let line = event.line else { rungLine = nil; return false }
        if !line.nearEnd { rungLine = nil; return false }
        guard event.action == .key || event.action == .space, rungLine != line.startUTF16 else { return false }
        rungLine = line.startUTF16
        return true
    }
}

protocol TypewriterSoundOutput: AnyObject {
    func prepare()
    func play(_ cue: TypewriterCue, profile: TypewriterProfile, gain: Float)
    func stopAll()
    func playReturn(style: CarriageReturnStyle, profile: TypewriterProfile, gain: Float)
    func playMechanical(_ kind: ErikaSoundKind, gain: Float)
}
extension TypewriterSoundOutput {
    func playMechanical(_ kind: ErikaSoundKind, gain: Float) { play(kind.cue,profile:.erika,gain:gain) }
    func playReturn(style: CarriageReturnStyle, profile: TypewriterProfile, gain: Float) {
        if style != .silent { play(.enter,profile:profile,gain:gain) }
    }
}
final class SilentTypewriterOutput: TypewriterSoundOutput {
    func prepare() {}
    func play(_ cue: TypewriterCue, profile: TypewriterProfile, gain: Float) {}
    func stopAll() {}
}

@MainActor final class TypewriterSoundController: ObservableObject {
    nonisolated static let storageKey = "PlatenMac.typewriter-sound.v1"
    @Published private(set) var settings: TypewriterSoundSettings
    @Published private(set) var errorMessage: String?
    private let preferences: AppearancePreferences
    private let output: TypewriterSoundOutput
    private var bell = TypewriterBellGate()
    private var atmosphere = AtmosphereSettings()
    private var atmosphereClients = Set<UUID>()
    func setAtmosphere(_ value: AtmosphereSettings, client: UUID, active: Bool) {
        let old = atmosphereClients
        if active { atmosphereClients.insert(client) } else { atmosphereClients.remove(client) }
        guard value != atmosphere || old != atmosphereClients else { return }
        atmosphere = value
        synchronizeAtmosphere()
    }
    func removeAtmosphereClient(_ client: UUID) {
        guard atmosphereClients.remove(client) != nil else { return }
        synchronizeAtmosphere()
    }
    private func synchronizeAtmosphere() {
        let gain = AtmosphericSynthesis.gain(atmosphere:atmosphere,sound:settings,active:!atmosphereClients.isEmpty)
        (output as? AtmosphericSoundOutput)?.setAtmosphere(enabled:gain > 0,volume:gain)
    }
    init(preferences: AppearancePreferences = UserDefaults.standard, output: TypewriterSoundOutput) {
        self.preferences = preferences
        self.output = output
        let stored = preferences.data(forKey: Self.storageKey).flatMap { try? JSONDecoder().decode(TypewriterSoundSettings.self, from: $0) }
        settings = stored?.validated() ?? TypewriterSoundSettings()
        if let stored, stored != settings, let data = try? JSONEncoder().encode(settings) {
            preferences.set(data,forKey:Self.storageKey)
        }
    }
    static func production() -> TypewriterSoundController {
        let output = AVTypewriterOutput()
        let controller = TypewriterSoundController(output: output)
        output.onError = { [weak controller] message in controller?.errorMessage = message }
        output.onReady = { [weak controller] in controller?.errorMessage = nil }
        return controller
    }
    func update(_ value: TypewriterSoundSettings) {
        let next = value.validated()
        guard next != settings else { return }
        let resetGate = next.enabled != settings.enabled || next.profile != settings.profile || next.bellEnabled != settings.bellEnabled || next.bellCharacters != settings.bellCharacters
        // Stop current tails and invalidate already queued sounds before publishing mute/profile/volume changes.
        output.stopAll()
        if resetGate { bell.reset() }
        settings = next
        if let data = try? JSONEncoder().encode(next) { preferences.set(data, forKey: Self.storageKey) }
        if next.enabled { output.prepare() }
        synchronizeAtmosphere()
    }
    func toggleMute() { var next = settings; next.enabled.toggle(); update(next) }
    func prepare() { if settings.enabled { output.prepare(); synchronizeAtmosphere() } }
    func handle(_ event: TypewriterEditEvent) {
        guard settings.enabled else { return }
        let cue: TypewriterCue = event.action == .enter ? .enter : .key
        let adjusted = TypewriterEditEvent(action:event.action,documentID:event.documentID,line:event.line?.threshold(settings.bellCharacters))
        let ring = bell.shouldRing(adjusted)
        if cue == .key, settings.profile == .erika {
            let kind: ErikaSoundKind = event.action == .space ? .space : event.action == .deletion ? .back : .strike
            let gain = settings.gain(for:.key)
            if gain > 0 { output.playMechanical(kind,gain:gain) }
        } else { emit(cue) }
        if ring { emit(.bell) }
    }
    func previewBell() { emit(.bell) }
    func previewReturn() { emit(.enter) }
    private func emit(_ cue: TypewriterCue) {
        let gain = settings.gain(for: cue)
        guard gain > 0 else { return }
        if settings.profile == .erika && (cue == .bell || (cue == .enter && settings.returnStyle == .machine)) {
            output.playMechanical(cue == .bell ? .bell : .carriageReturn,gain:gain)
        } else if cue == .enter { output.playReturn(style:settings.returnStyle,profile:settings.profile,gain:gain) }
        else { output.play(cue, profile: settings.profile, gain: gain) }
    }
}

/// Original deterministic synthesis, not sampled or derived from third-party recordings.
enum TypewriterSynthesis {
    static let sampleRate = 44_100.0
    static func returnSamples(profile: TypewriterProfile, style: CarriageReturnStyle) -> [Float] {
        if style == .machine { return samples(profile:profile,cue:.enter) }
        if style == .silent { return [] }
        let duration: Double = style == .knock ? 0.075 : style == .glide ? 0.32 : 0.27
        var seed: UInt64 = 9471
        var filtered = 0.0
        let body: [Float] = (0..<Int(sampleRate * duration)).map { i in
            let t = Double(i)/sampleRate
            seed = seed &* 6364136223846793005 &+ 1
            let noise = Double(seed >> 33)/Double(UInt32.max >> 1)*2-1
            filtered = filtered * 0.86 + noise * 0.14
            let tail = min(1,(duration-t)/0.012), attack = min(1,t/0.002)
            let value: Double
            switch style {
            case .ratchet: value = (0.33*noise*pow(max(0,sin(2 * .pi * 65*t)),8) + 0.2*sin(2 * .pi * 105*t)*exp(-t*30))*exp(-t*9)
            case .glide: value = 0.32*filtered*sin(.pi*t/duration)*exp(-t*5)
            case .resonant: value = (0.25*sin(2 * .pi * 430*t)+0.12*sin(2 * .pi * 1170*t))*exp(-t*18)
            case .knock: value = (0.32*sin(2 * .pi * 120*t)+0.15*filtered)*exp(-t*65)
            default: value = (0.3*filtered+0.2*sin(2 * .pi * 110*t))*exp(-t*18)
            }
            return Float(value*attack*tail)
        }
        if style == .bellReturn {
            // One composite cue; no second bell event or player is scheduled.
            let bell = samples(profile:profile,cue:.bell)
            var combined = bell
            let offset = Int(sampleRate*0.08)
            for i in body.indices { combined[i+offset] = max(-0.95,min(0.95,combined[i+offset]+body[i])) }
            return combined
        }
        return body
    }
    static func samples(profile: TypewriterProfile, cue: TypewriterCue, variant: Int = 0) -> [Float] {
        let duration: Double = cue == .bell ? 0.72 : cue == .enter ? 0.22 : 0.065
        let softness: Double = profile == .soft ? 0.45 : profile == .gothic ? 0.72 : 1
        let frequency: Double = profile == .office ? 1900 : profile == .classic ? 1350 : profile == .soft ? 620 : 410
        var seed: UInt64 = 0xC0FFEE &+ UInt64(max(0, variant)) &* 171
        var lowNoise = 0.0
        return (0..<Int(sampleRate * duration)).map { index in
            let t = Double(index) / sampleRate
            seed = seed &* 6364136223846793005 &+ 1
            let noise = Double(seed >> 33) / Double(UInt32.max >> 1) * 2 - 1
            lowNoise = lowNoise * 0.78 + noise * 0.22
            let filtered = profile == .classic || profile == .office ? noise : lowNoise
            let attack = min(1, t / 0.0015)
            let tail = min(1, (duration - t) / 0.009)
            let value: Double
            switch cue {
            case .key:
                let f = frequency * (1 + Double(variant % 4) * 0.037)
                let strike = (0.40 * filtered + 0.25 * sin(2 * .pi * f * t)) * exp(-t * 135)
                let reboundTime = max(0, t - 0.017)
                let rebound = t >= 0.017 ? 0.16 * filtered * exp(-reboundTime * 100) : 0
                value = (strike + rebound) * softness
            case .enter:
                let clunk = 0.35 * sin(2 * .pi * (profile == .gothic ? 88 : 130) * t) * exp(-t * 30)
                let carriage = 0.25 * filtered * exp(-t * 18) * (0.5 + 0.5 * sin(2 * .pi * 48 * t))
                value = (clunk + carriage) * softness
            case .bell:
                let f = profile == .classic ? 1820.0 : profile == .soft ? 1520.0 : 1070.0
                value = (0.25 * sin(2 * .pi * f * t) * exp(-t * 8) + 0.11 * sin(2 * .pi * f * 2.73 * t) * exp(-t * 15) + 0.06 * sin(2 * .pi * f * 4.12 * t) * exp(-t * 25)) * softness
            }
            return Float(max(-0.95, min(0.95, value * attack * tail)))
        }
    }
    // Offline QA samples only; not a document export format or an app menu action.
    static func waveData(_ samples: [Float]) -> Data {
        var data = Data()
        func ascii(_ string: String) { data.append(contentsOf: string.utf8) }
        func u16(_ value: UInt16) { var n = value.littleEndian; withUnsafeBytes(of: &n) { data.append(contentsOf: $0) } }
        func u32(_ value: UInt32) { var n = value.littleEndian; withUnsafeBytes(of: &n) { data.append(contentsOf: $0) } }
        ascii("RIFF"); u32(UInt32(36 + samples.count * 2)); ascii("WAVEfmt "); u32(16); u16(1); u16(1)
        u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16); ascii("data"); u32(UInt32(samples.count * 2))
        for sample in samples { u16(UInt16(bitPattern: Int16(max(-1, min(1, sample)) * 32767))) }
        return data
    }
    static func demo(profile: TypewriterProfile) -> [Float] {
        var result: [Float] = []
        func append(_ cue: TypewriterCue, pause: Double, variant: Int = 0) {
            result += samples(profile: profile, cue: cue, variant: variant)
            result += [Float](repeating: 0, count: Int(sampleRate * pause))
        }
        for i in 0..<8 { append(.key, pause: 0.065, variant: i % 4) }
        append(.bell, pause: 0.12)
        append(.enter, pause: 0.20)
        return result
    }
}
