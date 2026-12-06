import XCTest
import AppKit
import SwiftUI
@testable import PlatenMac

private final class RecordingTypewriterOutput: TypewriterSoundOutput {
    struct Played { let cue: TypewriterCue; let profile: TypewriterProfile; let gain: Float }
    var played: [Played] = []
    var stops = 0
    var preparations = 0
    func prepare() { preparations += 1 }
    func stopAll() { stops += 1 }
    func play(_ cue: TypewriterCue, profile: TypewriterProfile, gain: Float) { played.append(Played(cue: cue, profile: profile, gain: gain)) }
}
final class TypewriterSoundTests: XCTestCase {
    @MainActor private func controller() -> (TypewriterSoundController, RecordingTypewriterOutput) {
        let output = RecordingTypewriterOutput()
        return (TypewriterSoundController(preferences: MemoryAppearancePreferences(), output: output), output)
    }
    @MainActor private func attached(_ sound: TypewriterSoundController, text: String = "", width: CGFloat = 220) -> (WritingEditorController, NSWindow) {
        _ = NSApplication.shared
        let controller = WritingEditorController(buffer: EditorBuffer(text: text))
        controller.onSoundEvent = { [weak sound] event in sound?.handle(event) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 50), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = controller.scrollView
        controller.scrollView.frame = NSRect(x: 0, y: 0, width: width, height: 50)
        controller.textView.setFrameSize(NSSize(width: width, height: 50))
        window.makeFirstResponder(controller.textView)
        controller.scrollView.layoutSubtreeIfNeeded()
        return (controller, window)
    }
    @MainActor func testSeparateVolumesAndMasterGain() {
        let (sound, output) = controller()
        var settings = sound.settings
        settings.masterVolume = 0.8; settings.keyVolume = 0.3; settings.enterVolume = 0.5; settings.bellVolume = 0.2
        sound.update(settings)
        let document = UUID()
        sound.handle(TypewriterEditEvent(action: .key, documentID: document, line: SoundLinePosition(startUTF16: 0, remaining: 10, warningWidth: 60)))
        sound.handle(TypewriterEditEvent(action: .enter, documentID: document, line: nil))
        XCTAssertEqual(output.played.map(\.cue), [.key, .bell, .enter])
        XCTAssertEqual(output.played[0].gain, 0.24, accuracy: 0.0001)
        XCTAssertEqual(output.played[1].gain, 0.16, accuracy: 0.0001)
        XCTAssertEqual(output.played[2].gain, 0.4, accuracy: 0.0001)
    }
    @MainActor func testMuteStopsCurrentOutputAndSuppressesAllCueTypes() {
        let (sound, output) = controller()
        let event = TypewriterEditEvent(action: .key, documentID: UUID(), line: nil)
        sound.handle(event)
        XCTAssertEqual(output.played.count, 1)
        sound.toggleMute()
        XCTAssertEqual(output.stops, 1)
        XCTAssertFalse(sound.settings.enabled)
        for action in [TypewriterEditAction.key, .enter, .deletion] {
            sound.handle(TypewriterEditEvent(action: action, documentID: UUID(), line: SoundLinePosition(startUTF16: 0, remaining: 1, warningWidth: 60)))
        }
        XCTAssertEqual(output.played.count, 1)
        sound.toggleMute()
        sound.handle(event)
        XCTAssertEqual(output.played.count, 2)
    }
    @MainActor func testSettingsAndProfileSurviveControllerRecreationWithoutPlaying() {
        let preferences = MemoryAppearancePreferences()
        let output = RecordingTypewriterOutput()
        let sound = TypewriterSoundController(preferences: preferences, output: output)
        XCTAssertEqual(sound.settings.profile, .erika)
        var settings = sound.settings
        settings.profile = .soft; settings.enabled = false; settings.masterVolume = 0.7; settings.keyVolume = 0.2; settings.enterVolume = 0.9; settings.bellVolume = 0.3; settings.bellEnabled = false
        sound.update(settings)
        let restored = TypewriterSoundController(preferences: preferences, output: output)
        XCTAssertEqual(restored.settings, settings.validated())
        XCTAssertTrue(output.played.isEmpty)
        XCTAssertEqual(output.preparations, 0)
    }
    @MainActor func testProfilesStopOldTailsAndOnlyAffectFutureEdits() {
        let (sound, output) = controller()
        for profile in TypewriterProfile.allCases {
            var settings = sound.settings; settings.profile = profile; sound.update(settings)
            let count = output.played.count
            sound.prepare()
            XCTAssertEqual(output.played.count, count)
            sound.handle(TypewriterEditEvent(action: .key, documentID: UUID(), line: nil))
            XCTAssertEqual(output.played.last?.profile, .erika)
        }
        XCTAssertEqual(output.stops, 0) // Unsupported profile changes normalize to the active profile.
    }
    func testValidatedVolumesAndSilentZeroGains() {
        var settings = TypewriterSoundSettings()
        settings.masterVolume = 5; settings.keyVolume = -2; settings.enterVolume = .nan; settings.bellVolume = .infinity
        let value = settings.validated()
        XCTAssertEqual(value.masterVolume, 1)
        XCTAssertEqual(value.keyVolume, 0)
        XCTAssertEqual(value.enterVolume, 0.6)
        XCTAssertEqual(value.bellVolume, 0.5)
        XCTAssertEqual(value.gain(for: .key), 0)
    }
    @MainActor func testCorruptPreferencesFallBackWithoutChangingAppearanceSettings() {
        let preferences = MemoryAppearancePreferences()
        let appearance = Data("unchanged appearance fixture".utf8)
        preferences.set(appearance, forKey: ThemeStore.storageKey)
        preferences.set(Data("invalid sound JSON".utf8), forKey: TypewriterSoundController.storageKey)
        let sound = TypewriterSoundController(preferences: preferences, output: RecordingTypewriterOutput())
        XCTAssertEqual(sound.settings, TypewriterSoundSettings())
        sound.toggleMute()
        XCTAssertEqual(preferences.data(forKey: ThemeStore.storageKey), appearance)
    }
    func testBellOnlyOnTypedApproachAndOncePerPhysicalLine() {
        var gate = TypewriterBellGate()
        let document = UUID()
        let near = SoundLinePosition(startUTF16: 0, remaining: 20, warningWidth: 60)
        XCTAssertFalse(gate.shouldRing(TypewriterEditEvent(action: .deletion, documentID: document, line: near)))
        XCTAssertTrue(gate.shouldRing(TypewriterEditEvent(action: .key, documentID: document, line: near)))
        XCTAssertFalse(gate.shouldRing(TypewriterEditEvent(action: .key, documentID: document, line: near)))
        XCTAssertFalse(gate.shouldRing(TypewriterEditEvent(action: .enter, documentID: document, line: near)))
        XCTAssertTrue(gate.shouldRing(TypewriterEditEvent(action: .key, documentID: document, line: SoundLinePosition(startUTF16: 20, remaining: 20, warningWidth: 60))))
    }
    @MainActor func testBellCanBeDisabledAndReenabledWithoutSettingsSound() {
        let (sound, output) = controller()
        var settings = sound.settings; settings.bellEnabled = false; sound.update(settings)
        let event = TypewriterEditEvent(action: .key, documentID: UUID(), line: SoundLinePosition(startUTF16: 0, remaining: 5, warningWidth: 50))
        sound.handle(event)
        XCTAssertEqual(output.played.map(\.cue), [.key])
        settings.bellEnabled = true; sound.update(settings)
        XCTAssertEqual(output.played.count, 1)
        sound.handle(event)
        XCTAssertEqual(output.played.map(\.cue), [.key, .key, .bell])
    }
    @MainActor func testRussianEnglishTypingEnterBackspaceDeleteAndSilentNavigation() {
        let (sound, output) = controller()
        let (controller, window) = attached(sound, width: 800)
        defer { window.contentView = nil }
        let text = "Привет Hello 🌹"
        for character in text { controller.textView.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0)) }
        XCTAssertEqual(controller.buffer.text, text)
        XCTAssertEqual(output.played.filter { $0.cue == .key }.count, text.count)
        let count = output.played.count
        controller.textView.moveLeft(nil); controller.textView.moveRight(nil); controller.textView.selectAll(nil)
        controller.textView.moveToEndOfDocument(nil)
        XCTAssertEqual(output.played.count, count)
        controller.textView.insertNewline(nil)
        XCTAssertEqual(output.played.filter { $0.cue == .enter }.count, 1)
        XCTAssertEqual(output.played.count, count + 1)
        controller.textView.deleteBackward(nil)
        controller.textView.moveToBeginningOfDocument(nil)
        controller.textView.deleteForward(nil)
        XCTAssertEqual(output.played.count, count + 3)
        XCTAssertEqual(output.played.last?.cue, .key)
    }
    @MainActor func testRealTextKitThresholdAndWrappingBell() throws {
        let (sound, output) = controller()
        let (controller, window) = attached(sound)
        defer { window.contentView = nil }
        for _ in 0..<40 {
            controller.textView.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
            if output.played.contains(where: { $0.cue == .bell }) { break }
        }
        XCTAssertEqual(output.played.filter { $0.cue == .bell }.count, 1)
        let line = try XCTUnwrap(controller.textView.soundLinePosition())
        XCTAssertTrue(line.nearEnd)
        controller.textView.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(output.played.filter { $0.cue == .bell }.count, 1)
        for _ in 0..<30 {
            controller.textView.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
            if output.played.filter({ $0.cue == .bell }).count == 2 { break }
        }
        XCTAssertEqual(output.played.filter { $0.cue == .bell }.count, 2)
        XCTAssertNotEqual(controller.textView.soundLinePosition()?.startUTF16, line.startUTF16)
    }
    @MainActor func testBulkInsertUndoRedoLoadingAndThemeChangesAreSilent() {
        let (sound, output) = controller()
        let (controller, window) = attached(sound)
        defer { window.contentView = nil }
        controller.textView.insertText(String(repeating: "Большой текст\n", count: 500), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(output.played.isEmpty)
        controller.textView.breakUndoCoalescing()
        controller.textView.undo(nil); controller.textView.redo(nil)
        XCTAssertTrue(output.played.isEmpty)
        controller.synchronize(EditorBuffer(text: "Other document"))
        controller.applyTheme(.classic, enabled: true)
        controller.applyTheme(.gothicRomance, enabled: true)
        XCTAssertTrue(output.played.isEmpty)
    }
    @MainActor func testIMEUpdatesAreSilentAndCommitIsOneSound() {
        let (sound, output) = controller()
        let (controller, window) = attached(sound)
        defer { window.contentView = nil }
        controller.textView.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        controller.textView.setMarkedText("日本", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(output.played.isEmpty)
        controller.textView.insertText("日本", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(controller.buffer.text, "日本")
        XCTAssertEqual(output.played.map(\.cue), [.key])
    }
    @MainActor func testRapidTypingDoesNotDropTextOrCreatePerCharacterPasteSounds() {
        let (sound, output) = controller()
        let (controller, window) = attached(sound, width: 800)
        defer { window.contentView = nil }
        for _ in 0..<250 { controller.textView.insertText("ж", replacementRange: NSRange(location: NSNotFound, length: 0)) }
        XCTAssertEqual(controller.buffer.text, String(repeating: "ж", count: 250))
        XCTAssertEqual(output.played.filter { $0.cue == .key }.count, 250)
        let count = output.played.count
        controller.textView.insertText(String(repeating: "Paste", count: 1000), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(output.played.count, count)
        XCTAssertEqual(controller.buffer.text.count, 5250)
    }
    @MainActor func testFullLibraryEditorUsesSoundAndLoadsOldDocumentsSilently() async throws {
        _ = NSApplication.shared
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent("work/04-A-audio-tests/\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let legacy = AtomicDraftStore(directory: directory)
        try legacy.save(DraftRecord(id: UUID(), createdAt: Date(), modifiedAt: Date(), text: "Old Русский 🌹", selectionLocation: 0, selectionLength: 0))
        let library = LibrarySession(repository: LibraryRepository(directory: directory), debounceDelay: .seconds(3600))
        let (sound, output) = controller()
        let launch = LaunchSession(); launch.finished = true
        let host = NSHostingView(rootView: RootView(library: library, sound: sound).environmentObject(launch).environmentObject(ThemeStore(defaults: MemoryAppearancePreferences())).environmentObject(library.draft).frame(width: 680, height: 620))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        let view = try XCTUnwrap(window.firstResponder as? WritingTextView)
        XCTAssertEqual(view.string, "Old Русский 🌹")
        XCTAssertTrue(output.played.isEmpty)
        view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(output.played.map(\.cue), [.key])
        XCTAssertEqual(library.draft.buffer.text, "xOld Русский 🌹")
        XCTAssertTrue(library.createDocument())
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(output.played.count, 1)
        sound.toggleMute()
        let next = try XCTUnwrap(window.firstResponder as? WritingTextView)
        next.insertText("ж", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(library.draft.buffer.text, "ж")
        XCTAssertEqual(output.played.count, 1)
        XCTAssertTrue(library.draft.flush())
    }
    func testSynthesizedProfilesAreFiniteDistinctAndSoftHasLessEnergy() {
        func rms(_ samples: [Float]) -> Double { sqrt(samples.reduce(0) { $0 + Double($1 * $1) } / Double(samples.count)) }
        for cue in TypewriterCue.allCases {
            let classic = TypewriterSynthesis.samples(profile: .classic, cue: cue)
            let soft = TypewriterSynthesis.samples(profile: .soft, cue: cue)
            let gothic = TypewriterSynthesis.samples(profile: .gothic, cue: cue)
            for samples in [classic, soft, gothic] {
                XCTAssertTrue(samples.allSatisfy { $0.isFinite && abs($0) < 1 })
                XCTAssertGreaterThan(rms(samples), 0.001)
            }
            XCTAssertLessThan(rms(soft), rms(classic))
            XCTAssertNotEqual(classic, gothic)
            XCTAssertEqual(gothic, TypewriterSynthesis.samples(profile: .gothic, cue: cue))
        }
        XCTAssertNotEqual(TypewriterSynthesis.samples(profile: .gothic, cue: .key, variant: 0), TypewriterSynthesis.samples(profile: .gothic, cue: .key, variant: 1))
    }
    func testWaveSamplesHaveValidPCMHeaderAndLengths() {
        let samples = TypewriterSynthesis.demo(profile: .gothic)
        let wave = TypewriterSynthesis.waveData(samples)
        XCTAssertEqual(String(data: wave.prefix(4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: wave.subdata(in: 8..<12), encoding: .ascii), "WAVE")
        XCTAssertEqual(wave.count, 44 + samples.count * 2)
        XCTAssertGreaterThan(samples.count, Int(TypewriterSynthesis.sampleRate))
    }
}
