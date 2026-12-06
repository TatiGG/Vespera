import XCTest
@testable import PlatenMac

private final class ReturnRecordingOutput: TypewriterSoundOutput {
    var cues: [TypewriterCue] = []
    var returns: [(CarriageReturnStyle, Float)] = []
    func prepare() {}
    func stopAll() {}
    func play(_ cue: TypewriterCue, profile: TypewriterProfile, gain: Float) { cues.append(cue) }
    func playReturn(style: CarriageReturnStyle, profile: TypewriterProfile, gain: Float) {
        if style != .silent { returns.append((style,gain)) }
    }
}
final class SoundRedesignTests: XCTestCase {
    func testLegacySettingsKeepAllExistingValues() throws {
        let data = Data(#"{"enabled":false,"profile":"soft","masterVolume":0.7,"keyVolume":0.2,"enterVolume":0.9,"bellVolume":0.3,"bellEnabled":false}"#.utf8)
        let value = try JSONDecoder().decode(TypewriterSoundSettings.self,from:data)
        XCTAssertFalse(value.enabled)
        XCTAssertEqual(value.profile,.soft)
        XCTAssertEqual(value.masterVolume,0.7)
        XCTAssertEqual(value.keyVolume,0.2)
        XCTAssertEqual(value.enterVolume,0.9)
        XCTAssertEqual(value.bellVolume,0.3)
        XCTAssertFalse(value.bellEnabled)
        XCTAssertEqual(value.returnStyle,.glide)
        XCTAssertEqual(value.bellCharacters,8)
    }
    @MainActor func testReturnStyleThresholdAndVolumesPersistWithoutPlaying() {
        let prefs = MemoryAppearancePreferences(), output = ReturnRecordingOutput()
        let sound = TypewriterSoundController(preferences:prefs,output:output)
        var settings = sound.settings
        settings.profile = .office; settings.returnStyle = .bellReturn; settings.bellCharacters = 12
        settings.enterVolume = 0.25
        sound.update(settings)
        let restored = TypewriterSoundController(preferences:prefs,output:output)
        XCTAssertEqual(restored.settings,settings.validated())
        XCTAssertTrue(output.cues.isEmpty); XCTAssertTrue(output.returns.isEmpty)
    }
    @MainActor func testLegacyCompositeReturnMigratesToSingleGlideAndPreviewsRespectMute() {
        let output = ReturnRecordingOutput()
        let sound = TypewriterSoundController(preferences:MemoryAppearancePreferences(),output:output)
        var settings = sound.settings; settings.returnStyle = .bellReturn
        sound.update(settings)
        sound.handle(TypewriterEditEvent(action:.enter,documentID:UUID(),line:nil))
        XCTAssertEqual(output.returns.count,1)
        XCTAssertEqual(output.returns.first?.0,.glide)
        XCTAssertTrue(output.cues.isEmpty)
        sound.previewReturn(); sound.previewBell()
        XCTAssertEqual(output.returns.count,2); XCTAssertEqual(output.cues,[.bell])
        settings.returnStyle = .silent; sound.update(settings); sound.previewReturn()
        XCTAssertEqual(output.returns.count,3) // Legacy silent return migrates; global mute remains available.
        sound.toggleMute(); sound.previewBell(); sound.previewReturn()
        XCTAssertEqual(output.cues,[.bell]); XCTAssertEqual(output.returns.count,3)
    }
    @MainActor func testConfiguredCharacterThresholdAndSingleBellPerApproach() {
        let output = ReturnRecordingOutput()
        let sound = TypewriterSoundController(preferences:MemoryAppearancePreferences(),output:output)
        var settings = sound.settings; settings.bellCharacters = 3; sound.update(settings)
        let id = UUID()
        func event(_ remaining: Double, action: TypewriterEditAction = .key) -> TypewriterEditEvent {
            TypewriterEditEvent(action:action,documentID:id,line:SoundLinePosition(startUTF16:0,remaining:remaining,warningWidth:80,characterWidth:10))
        }
        sound.handle(event(40)); XCTAssertFalse(output.cues.contains(.bell))
        sound.handle(event(30)); sound.handle(event(20)); sound.handle(event(10,action:.deletion)); sound.handle(event(20))
        XCTAssertEqual(output.cues.filter { $0 == .bell }.count,1)
        sound.handle(event(60,action:.deletion)); sound.handle(event(30))
        XCTAssertEqual(output.cues.filter { $0 == .bell }.count,2)
    }
    func testThresholdValidationAndUnknownFutureOptionsFallback() throws {
        var settings = TypewriterSoundSettings(); settings.bellCharacters = 900
        XCTAssertEqual(settings.validated().bellCharacters,30)
        settings.bellCharacters = -20; XCTAssertEqual(settings.validated().bellCharacters,1)
        let value = try JSONDecoder().decode(TypewriterSoundSettings.self,from:Data(#"{"returnStyle":"future","profile":"future","keyVolume":0.3}"#.utf8))
        XCTAssertEqual(value.profile,.erika); XCTAssertEqual(value.returnStyle,.glide); XCTAssertEqual(value.keyVolume,0.3)
    }
    func testOriginalReturnSynthesisIsDistinctFiniteBoundedAndDeterministic() {
        for profile in TypewriterProfile.allCases {
            var fingerprints = Set<Data>()
            for style in CarriageReturnStyle.allCases {
                let samples = TypewriterSynthesis.returnSamples(profile:profile,style:style)
                XCTAssertEqual(samples,TypewriterSynthesis.returnSamples(profile:profile,style:style))
                if style == .silent { XCTAssertTrue(samples.isEmpty); continue }
                XCTAssertTrue(samples.allSatisfy { $0.isFinite && abs($0) < 1 })
                XCTAssertTrue(samples.contains { abs($0) > 0.01 })
                fingerprints.insert(TypewriterSynthesis.waveData(samples))
            }
            XCTAssertEqual(fingerprints.count,6)
        }
        XCTAssertNotEqual(TypewriterSynthesis.samples(profile:.office,cue:.key),TypewriterSynthesis.samples(profile:.classic,cue:.key))
    }
}
