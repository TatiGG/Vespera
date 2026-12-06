import XCTest
import AppKit
@testable import PlatenMac

private final class SimplifiedRecordingOutput: TypewriterSoundOutput {
    var keys: [ErikaSoundKind] = []
    var returns: [CarriageReturnStyle] = []
    var legacy: [TypewriterCue] = []
    func prepare() {}
    func stopAll() {}
    func play(_ cue: TypewriterCue, profile: TypewriterProfile, gain: Float) { legacy.append(cue) }
    func playMechanical(_ kind: ErikaSoundKind, gain: Float) { keys.append(kind) }
    func playReturn(style: CarriageReturnStyle, profile: TypewriterProfile, gain: Float) { returns.append(style) }
}
final class SimplifiedSoundTests: XCTestCase {
    @MainActor func testEveryLegacyProfileAndReturnMigrateWithoutChangingOtherPreferences() throws {
        for profile in TypewriterProfile.allCases {
            for style in CarriageReturnStyle.allCases {
                let prefs = MemoryAppearancePreferences()
                let unrelated = Data("unchanged theme and documents".utf8)
                prefs.set(unrelated,forKey:ThemeStore.storageKey)
                var old = TypewriterSoundSettings()
                old.profile = profile; old.returnStyle = style
                old.enabled = false; old.masterVolume = 0.71; old.keyVolume = 0.21
                old.enterVolume = 0.43; old.bellVolume = 0.37; old.bellEnabled = false; old.bellCharacters = 11
                prefs.set(try JSONEncoder().encode(old),forKey:TypewriterSoundController.storageKey)
                let output = SimplifiedRecordingOutput()
                let sound = TypewriterSoundController(preferences:prefs,output:output)
                XCTAssertEqual(sound.settings,old.validated())
                XCTAssertEqual(sound.settings.profile,.erika); XCTAssertEqual(sound.settings.returnStyle,.glide)
                XCTAssertEqual(sound.settings.masterVolume,0.71); XCTAssertEqual(sound.settings.keyVolume,0.21)
                XCTAssertEqual(sound.settings.enterVolume,0.43); XCTAssertEqual(sound.settings.bellVolume,0.37)
                XCTAssertFalse(sound.settings.enabled); XCTAssertFalse(sound.settings.bellEnabled)
                XCTAssertEqual(sound.settings.bellCharacters,11)
                let stored = try JSONDecoder().decode(TypewriterSoundSettings.self,from:prefs.data(forKey:TypewriterSoundController.storageKey)!)
                XCTAssertEqual(stored.profile,.erika); XCTAssertEqual(stored.returnStyle,.glide)
                XCTAssertEqual(prefs.data(forKey:ThemeStore.storageKey),unrelated)
                XCTAssertTrue(output.keys.isEmpty); XCTAssertTrue(output.returns.isEmpty)
            }
        }
    }
    @MainActor func testEnterAtWarningThresholdIsOneGlideAndSynchronizesRealCaret() {
        _ = NSApplication.shared
        let soundOutput = SimplifiedRecordingOutput()
        let sound = TypewriterSoundController(preferences:MemoryAppearancePreferences(),output:soundOutput)
        let editor = WritingEditorController(buffer:EditorBuffer(text:""))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:500,height:50),styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = editor.scrollView; defer { window.contentView = nil }
        editor.scrollView.frame = window.contentView!.bounds
        editor.textView.setFrameSize(NSSize(width:500,height:50))
        window.makeFirstResponder(editor.textView)
        editor.onSoundEvent = { sound.handle($0) }
        editor.textView.insertText("Hello Привет",replacementRange:NSRange(location:NSNotFound,length:0))
        let before = editor.textView.caretPosition()!
        editor.textView.insertNewline(nil)
        let after = editor.textView.caretPosition()!
        XCTAssertTrue(editor.buffer.text.hasSuffix("\n"))
        XCTAssertLessThan(after.x,before.x)
        XCTAssertGreaterThan(after.y,before.y)
        XCTAssertEqual(soundOutput.returns,[.glide])
        XCTAssertTrue(soundOutput.keys.isEmpty); XCTAssertTrue(soundOutput.legacy.isEmpty)
        sound.handle(TypewriterEditEvent(action:.enter,documentID:UUID(),line:SoundLinePosition(startUTF16:0,remaining:0,warningWidth:90)))
        XCTAssertEqual(soundOutput.returns,[.glide,.glide])
        XCTAssertTrue(soundOutput.keys.isEmpty)
    }
    func testPreparedWavesHaveZeroEdgesNoGainBoostAndLowerVariantLevelSpread() throws {
        let original = try ErikaResources.loadBuffers(processed:false)
        let processed = try ErikaResources.loadBuffers()
        func rms(_ x: [Float]) -> Double { sqrt(x.reduce(0) { $0+Double($1*$1) }/Double(x.count)) }
        for kind in ErikaSoundKind.allCases {
            var before: [Double] = [], after: [Double] = []
            for name in kind.filenames {
                let a = original[name]!, b = processed[name]!
                let raw = Array(UnsafeBufferPointer(start:a.floatChannelData![0],count:Int(a.frameLength)))
                let samples = Array(UnsafeBufferPointer(start:b.floatChannelData![0],count:Int(b.frameLength)))
                XCTAssertEqual(samples.count,raw.count)
                XCTAssertEqual(samples.first,0); XCTAssertEqual(samples.last,0)
                XCTAssertTrue(samples.allSatisfy { $0.isFinite && abs($0) <= 0.501 })
                XCTAssertLessThanOrEqual(rms(samples),rms(raw)+0.00001)
                before.append(rms(raw)); after.append(rms(samples))
            }
            if before.count > 1 { XCTAssertLessThanOrEqual(after.max()!/after.min()!,before.max()!/before.min()!+0.01) }
        }
        let glide = TypewriterSynthesis.returnSamples(profile:.erika,style:.glide)
        XCTAssertLessThan(abs(glide.first!),0.00001); XCTAssertLessThan(abs(glide.last!),0.00001)
        XCTAssertTrue(glide.allSatisfy { $0.isFinite && abs($0) < 0.15 })
    }
    func testBusyVoicesAreNeverStolenAndReleaseOnActualCompletion() {
        var pool = TypewriterVoicePool()
        let indices = (0..<12).map { _ in pool.reserve(cue:.key,now:0,duration:0.3,holdsUntilCompletion:true)! }
        XCTAssertEqual(Set(indices).count,12)
        XCTAssertNil(pool.reserve(cue:.key,now:10_000_000_000,duration:0.3,holdsUntilCompletion:true))
        pool.release(indices[5])
        XCTAssertEqual(pool.reserve(cue:.key,now:10_000_000_000,duration:0.3,holdsUntilCompletion:true),indices[5])
        XCTAssertNotNil(pool.reserve(cue:.enter,now:0,duration:0.32,holdsUntilCompletion:true))
        XCTAssertNotNil(pool.reserve(cue:.bell,now:0,duration:1,holdsUntilCompletion:true))
        pool.reset(); XCTAssertEqual(pool.reserve(cue:.key,now:0,duration:0.3),0)
    }
    func testFastTypingOfflineMixHasHeadroomAndNoBoundarySteps() throws {
        let buffers = try ErikaResources.loadBuffers()
        var rotation = ErikaSampleRotation()
        var mix = [Float](repeating:0,count:44100*4)
        // 40 events/s at maximum user volume; this is sample arithmetic, not device playback.
        for event in 0..<120 {
            let kind: ErikaSoundKind = event % 9 == 0 ? .back : event % 6 == 0 ? .space : .strike
            let buffer = buffers[rotation.next(kind)]!
            let offset = event*1103
            for i in 0..<Int(buffer.frameLength) {
                mix[offset+i] += buffer.floatChannelData![0][i]*MechanicalAudioConditioning.outputHeadroom
            }
        }
        XCTAssertTrue(mix.allSatisfy { $0.isFinite && abs($0) < 1 })
        XCTAssertEqual(mix.first,0); XCTAssertEqual(mix.last,0)
    }
}
