import XCTest
import AppKit
import SwiftUI
@testable import PlatenMac

private final class FocusAudioOutput: TypewriterSoundOutput, AtmosphericSoundOutput {
    var ambient: [(Bool,Float)] = []
    var cues: [TypewriterCue] = []
    var stops = 0
    func prepare() {}
    func play(_ cue: TypewriterCue,profile: TypewriterProfile,gain: Float) { cues.append(cue) }
    func stopAll() { stops += 1 }
    func setAtmosphere(enabled: Bool,volume: Float) { ambient.append((enabled,volume)) }
}
@MainActor final class FocusModeTests: XCTestCase {
    func testFocusAndAudioSettingsPersistWithoutChangingOldChoices() throws {
        let preferences = MemoryAppearancePreferences()
        preferences.set(Data(#"{"rosesAnimated":false,"movement":"normal","inkImpression":false}"#.utf8),forKey:AtmosphereSettings.storageKey)
        let store = ThemeStore(defaults:preferences)
        XCTAssertFalse(store.atmosphere.focusMode)
        XCTAssertFalse(store.atmosphere.ambientEnabled)
        XCTAssertEqual(store.atmosphere.ambientVolume,0.22)
        store.atmosphere.focusMode = true
        store.atmosphere.ambientEnabled = true
        store.atmosphere.ambientVolume = 0.6
        let restored = ThemeStore(defaults:preferences)
        XCTAssertTrue(restored.atmosphere.focusMode)
        XCTAssertTrue(restored.atmosphere.ambientEnabled)
        XCTAssertEqual(restored.atmosphere.ambientVolume,0.6)
        XCTAssertFalse(restored.atmosphere.rosesAnimated)
        XCTAssertFalse(restored.atmosphere.inkImpression)
        XCTAssertEqual(restored.atmosphere.movement,.normal)
        let bad = try JSONDecoder().decode(AtmosphereSettings.self,from:Data(#"{"ambientVolume":900}"#.utf8))
        XCTAssertEqual(bad.ambientVolume,1)
        XCTAssertEqual(AtmosphereSettings(ambientVolume:.nan).ambientVolume,0.22)
    }
    func testEscapePriorityAlwaysProtectsOtherPanelsAndModals() {
        XCTAssertEqual(FocusPresentation.escape(studio:false,library:false,focused:true,modal:false),.focus)
        XCTAssertEqual(FocusPresentation.escape(studio:true,library:false,focused:true,modal:false),.studio)
        XCTAssertEqual(FocusPresentation.escape(studio:false,library:true,focused:true,modal:false),.library)
        XCTAssertEqual(FocusPresentation.escape(studio:true,library:true,focused:true,modal:true),.none)
        XCTAssertEqual(FocusPresentation.escape(studio:false,library:false,focused:false,modal:false),.none)
    }
    func testFocusCalmsLightAndDecorWithoutMutatingSettingsOrLayout() {
        let light = Lighting(color:.red,brightness:0.8,width:1.2,followsCarriage:true)
        let dimmed = FocusPresentation.lighting(light,enabled:true)
        XCTAssertEqual(dimmed.brightness,0.44,accuracy:0.001)
        XCTAssertEqual(dimmed.width,light.width)
        XCTAssertEqual(dimmed.followsCarriage,light.followsCarriage)
        XCTAssertEqual(FocusPresentation.lighting(light,enabled:false),light)
        let settings = AtmosphereSettings(focusMode:true)
        XCTAssertFalse(FocusPresentation.atmosphere(settings).rosesAnimated)
        XCTAssertTrue(settings.rosesAnimated)

    }
    func testAmbientAudioUsesExistingMasterMuteVolumeAndMultipleWindows() throws {
        let output = FocusAudioOutput()
        let sound = TypewriterSoundController(preferences:MemoryAppearancePreferences(),output:output)
        let first = UUID(), second = UUID()
        let settings = AtmosphereSettings(ambientEnabled:true,ambientVolume:0.4)
        sound.setAtmosphere(settings,client:first,active:true)
        XCTAssertTrue(try XCTUnwrap(output.ambient.last).0)
        XCTAssertEqual(try XCTUnwrap(output.ambient.last).1,0.2,accuracy:0.001)
        sound.setAtmosphere(settings,client:second,active:true)
        sound.removeAtmosphereClient(first)
        XCTAssertTrue(try XCTUnwrap(output.ambient.last).0)
        sound.toggleMute()
        XCTAssertFalse(try XCTUnwrap(output.ambient.last).0)
        XCTAssertGreaterThan(output.stops,0)
        sound.toggleMute()
        XCTAssertTrue(try XCTUnwrap(output.ambient.last).0)
        let count = output.ambient.count
        sound.handle(TypewriterEditEvent(action:.key,documentID:UUID(),line:nil))
        XCTAssertEqual(output.cues,[.key])
        XCTAssertEqual(output.ambient.count,count)
        var master = sound.settings; master.masterVolume = 0.25; sound.update(master)
        XCTAssertEqual(try XCTUnwrap(output.ambient.last).1,0.1,accuracy:0.001)
        sound.removeAtmosphereClient(second)
        XCTAssertFalse(try XCTUnwrap(output.ambient.last).0)
    }
    func testAmbientAudioStaysOffUntilExplicitlyEnabledAndVisible() {
        let output = FocusAudioOutput()
        let sound = TypewriterSoundController(preferences:MemoryAppearancePreferences(),output:output)
        let client = UUID()
        sound.setAtmosphere(AtmosphereSettings(focusMode:true),client:client,active:true)
        XCTAssertEqual(output.ambient.last?.0,false)
        sound.setAtmosphere(AtmosphereSettings(ambientEnabled:true),client:client,active:false)
        XCTAssertEqual(output.ambient.last?.0,false)
        sound.setAtmosphere(AtmosphereSettings(ambientEnabled:true,ambientVolume:0),client:client,active:true)
        XCTAssertEqual(output.ambient.last?.0,false)
    }
    func testSynthesisIsFiniteQuietAndContinuousAtLoopBoundary() {
        let samples = AtmosphericSynthesis.samples()
        XCTAssertEqual(samples.count,Int(8*TypewriterSynthesis.sampleRate))
        XCTAssertTrue(samples.allSatisfy { $0.isFinite && abs($0) < 0.15 })
        XCTAssertGreaterThan(samples.map {abs($0)}.max() ?? 0,0.02)
        XCTAssertEqual(AtmosphericSynthesis.sample(at:0),AtmosphericSynthesis.sample(at:8),accuracy:0.000001)
        XCTAssertLessThan(abs((samples.last ?? 0)-(samples.first ?? 0)),0.001)
    }
    private func attached(store: ThemeStore, buffer: EditorBuffer, draft: DraftSession? = nil) async throws -> (NSWindow,WritingTextView) {
        _ = NSApplication.shared
        let host = NSHostingView(rootView:EditorView(appearance:store,buffer:buffer,draftSession:draft).frame(width:680,height:620))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:680,height:620),styleMask:[.titled],backing:.buffered,defer:false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(150))
        return (window,try XCTUnwrap(window.firstResponder as? WritingTextView))
    }
    func testFocusSwitchKeepsNativeTextSelectionUndoAndActualCaretThenEscapeExits() async throws {
        let store = ThemeStore(defaults:MemoryAppearancePreferences())
        let buffer = EditorBuffer()
        let (window,text) = try await attached(store:store,buffer:buffer)
        defer { window.contentView = nil }
        text.insertText("Русский English",replacementRange:NSRange(location:NSNotFound,length:0))
        text.breakUndoCoalescing()
        let selection = text.selectedRange(), caret = text.caretPosition()
        store.atmosphere.focusMode = true
        try await Task.sleep(for:.milliseconds(80))
        XCTAssertTrue(window.firstResponder === text)
        XCTAssertEqual(text.selectedRange(),selection)
        XCTAssertEqual(text.caretPosition(),caret)
        text.insertText("!",replacementRange:NSRange(location:NSNotFound,length:0))
        XCTAssertEqual(buffer.text,"Русский English!")
        text.undo(nil)
        text.redo(nil)
        text.cancelOperation(nil)
        XCTAssertFalse(store.atmosphere.focusMode)
        XCTAssertEqual(buffer.text,"Русский English!")
    }
    func testEscapeDuringIMECompositionDoesNotExitFocus() async throws {
        let store = ThemeStore(defaults:MemoryAppearancePreferences())
        store.atmosphere.focusMode = true
        let (window,text) = try await attached(store:store,buffer:EditorBuffer())
        defer { window.contentView = nil }
        text.setMarkedText("にほん",selectedRange:NSRange(location:3,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
        XCTAssertTrue(text.hasMarkedText())
        text.cancelOperation(nil)
        XCTAssertTrue(store.atmosphere.focusMode)
    }
    func testFocusWritingStillAutosavesAndRestores() async throws {
        var root = URL(fileURLWithPath:#filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent("work/focus-save-tests/\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at:directory) }
        let repository = LibraryRepository(directory:directory)
        let library = LibrarySession(repository:repository,debounceDelay:.milliseconds(10))
        let store = ThemeStore(defaults:MemoryAppearancePreferences())
        store.atmosphere.focusMode = true
        let (window,text) = try await attached(store:store,buffer:library.draft.buffer,draft:library.draft)
        defer { window.contentView = nil }
        text.insertText("Focus / Письмо 🌹",replacementRange:NSRange(location:NSNotFound,length:0))
        try await Task.sleep(for:.milliseconds(180))
        XCTAssertEqual(try repository.load().activeDocument?.draft.text,"Focus / Письмо 🌹")
        XCTAssertEqual(LibrarySession(repository:repository).draft.buffer.text,"Focus / Письмо 🌹")
    }
    func testSaveFailureRemainsVisibleWhenFocusHidesNormalStatus() async throws {
        var root = URL(fileURLWithPath:#filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent("work/focus-error-tests/\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at:directory) }
        let draft = DraftSession(store:AtomicDraftStore(directory:directory,write:{ _,_ in throw CocoaError(.fileWriteNoPermission) }))
        _ = NSApplication.shared
        let host = NSHostingView(rootView:ZStack { PaperSurface(); DraftStatusView(session:draft,focused:true) }.frame(width:350,height:60))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:350,height:60),styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        func snapshot() throws -> NSBitmapImageRep {
            let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in:host.bounds))
            host.cacheDisplay(in:host.bounds,to:image)
            return image
        }
        try await Task.sleep(for:.milliseconds(30))
        let before = try snapshot()
        draft.buffer.text = "Unsaved"
        XCTAssertFalse(draft.flush())
        try await Task.sleep(for:.milliseconds(80))
        let after = try snapshot()
        var differences = 0
        for x in stride(from:0,to:after.pixelsWide,by:2) {
            for y in stride(from:0,to:after.pixelsHigh,by:2) {
                if before.colorAt(x:x,y:y) != after.colorAt(x:x,y:y) { differences += 1 }
            }
        }
        XCTAssertGreaterThan(differences,10)
        XCTAssertNotNil(draft.state.errorMessage)
    }
    func testFocusShadeLeavesCentralWritingPixelsUntouched() async throws {
        _ = NSApplication.shared
        func snapshot(_ focused: Bool) async throws -> NSBitmapImageRep {
            let host = NSHostingView(rootView:ZStack { PaperSurface(); if focused { FocusEdgeShade() } }.environment(\.platenTheme,.gothicRomance).frame(width:680,height:620))
            let window = NSWindow(contentRect:NSRect(x:0,y:0,width:680,height:620),styleMask:[.borderless],backing:.buffered,defer:false)
            window.contentView = host
            defer { window.contentView = nil }
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for:.milliseconds(30))
            let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in:host.bounds))
            host.cacheDisplay(in:host.bounds,to:image)
            return image
        }
        let off = try await snapshot(false), on = try await snapshot(true)
        let scale = Double(on.pixelsWide)/680
        for x in stride(from:46,through:634,by:21) {
            for y in stride(from:110,through:535,by:17) {
                let px=Int(Double(x)*scale),py=Int(Double(y)*scale)
                XCTAssertEqual(on.colorAt(x:px,y:py),off.colorAt(x:px,y:py))
            }
        }
    }
}
