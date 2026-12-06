import XCTest
import AppKit
import AVFoundation
@testable import PlatenMac

private final class ErikaRecordingOutput: TypewriterSoundOutput {
    var mechanical: [(ErikaSoundKind,Float)] = []
    var synthesized: [TypewriterCue] = []
    func prepare() {}
    func stopAll() {}
    func play(_ cue: TypewriterCue, profile: TypewriterProfile, gain: Float) { synthesized.append(cue) }
    func playMechanical(_ kind: ErikaSoundKind, gain: Float) { mechanical.append((kind,gain)) }
}
final class ErikaSoundTests: XCTestCase {
    func testAll23OriginalResourcesDecodeAndAttributionIsBundled() throws {
        let buffers = try ErikaResources.loadBuffers()
        XCTAssertEqual(buffers.count,23)
        XCTAssertEqual(ErikaSoundKind.strike.filenames.count,13)
        for buffer in buffers.values {
            XCTAssertEqual(buffer.format.sampleRate,44_100)
            XCTAssertEqual(buffer.format.channelCount,1)
            XCTAssertGreaterThan(buffer.frameLength,100)
            let samples = UnsafeBufferPointer(start:buffer.floatChannelData![0],count:Int(buffer.frameLength))
            XCTAssertTrue(samples.allSatisfy { $0.isFinite && abs($0) <= 1 })
            XCTAssertTrue(samples.contains { abs($0) > 0.001 })
        }
        for credit in ["Konrad Gutkowski","CC BY 4.0","_stubb","CC0 1.0","Изменения:","https://commons.wikimedia.org"] {
            XCTAssertTrue(ErikaResources.credits.contains(credit))
        }
    }
    func testEachCategoryRotatesWithoutAdjacentDuplicatesAndUsesEveryVariant() {
        var rotation = ErikaSampleRotation()
        for kind in ErikaSoundKind.allCases {
            let cycle = (0..<kind.filenames.count).map { _ in rotation.next(kind) }
            XCTAssertEqual(Set(cycle),Set(kind.filenames))
            XCTAssertEqual(rotation.next(kind),cycle.first)
            if kind.filenames.count > 1 {
                var previous = rotation.next(kind)
                for _ in 0..<100 {
                    let next = rotation.next(kind)
                    XCTAssertNotEqual(next,previous); previous = next
                }
            }
        }
    }
    @MainActor func testNativeTextEditsRouteStrikeSpaceBackGlideAndBellWithoutPasteStorm() throws {
        _ = NSApplication.shared
        let output = ErikaRecordingOutput()
        let sound = TypewriterSoundController(preferences:MemoryAppearancePreferences(),output:output)
        var settings = sound.settings; settings.profile = .erika; settings.bellEnabled = false
        settings.masterVolume = 0.8; settings.keyVolume = 0.25; settings.enterVolume = 0.5; settings.bellVolume = 0.75
        sound.update(settings)
        let editor = WritingEditorController(buffer:EditorBuffer(text:""))
        editor.onSoundEvent = { sound.handle($0) }
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:800,height:50),styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = editor.scrollView; defer { window.contentView = nil }
        editor.scrollView.frame = window.contentView!.bounds
        window.makeFirstResponder(editor.textView)
        editor.textView.insertText("Ж",replacementRange:NSRange(location:NSNotFound,length:0))
        editor.textView.insertText(" ",replacementRange:NSRange(location:NSNotFound,length:0))
        editor.textView.deleteBackward(nil)
        editor.textView.insertNewline(nil)
        XCTAssertEqual(output.mechanical.map(\.0),[.strike,.space,.back])
        XCTAssertEqual(output.mechanical[0].1,0.2,accuracy:0.0001)
        XCTAssertEqual(output.synthesized,[.enter])
        XCTAssertEqual(editor.buffer.text,"Ж\n")
        editor.textView.insertText(String(repeating:"Hello Привет\n",count:500),replacementRange:NSRange(location:NSNotFound,length:0))
        XCTAssertEqual(output.mechanical.count,3)
        editor.textView.moveLeft(nil); editor.textView.moveRight(nil)
        editor.textView.breakUndoCoalescing(); editor.textView.undo(nil); editor.textView.redo(nil)
        XCTAssertEqual(output.mechanical.count,3)
        settings.bellEnabled = true; sound.update(settings); sound.previewBell()
        XCTAssertEqual(output.mechanical.last?.0,.bell)
        XCTAssertEqual(output.mechanical.last!.1,0.6,accuracy:0.0001)
        XCTAssertEqual(output.synthesized,[.enter])
        sound.toggleMute(); sound.previewReturn(); sound.previewBell()
        XCTAssertEqual(output.mechanical.count,4)
    }
    @MainActor func testSelectionPersistsAndKeepsUserVolumesWhileLegacyReturnsMigrate() {
        let prefs = MemoryAppearancePreferences(), output = ErikaRecordingOutput()
        let sound = TypewriterSoundController(preferences:prefs,output:output)
        var settings = sound.settings
        settings.profile = .erika; settings.keyVolume = 0.13; settings.enterVolume = 0.27; settings.bellVolume = 0.39
        settings.returnStyle = .machine
        sound.update(settings)
        let restored = TypewriterSoundController(preferences:prefs,output:output)
        XCTAssertEqual(restored.settings,settings.validated())
        restored.previewReturn()
        XCTAssertTrue(output.mechanical.isEmpty); XCTAssertEqual(output.synthesized,[.enter])
        settings.returnStyle = .knock; restored.update(settings); restored.previewReturn()
        XCTAssertEqual(restored.settings.returnStyle,.glide)
        XCTAssertTrue(output.mechanical.isEmpty); XCTAssertEqual(output.synthesized,[.enter,.enter])
        restored.toggleMute(); restored.previewReturn()
        XCTAssertEqual(output.synthesized,[.enter,.enter])
    }
    func testEveryFileAndOverlappingVoicesRenderThroughAVAudioEngineOffline() throws {
        let buffers = try ErikaResources.loadBuffers()
        guard TypewriterAudioAvailability.playerAvailable else {
            throw XCTSkip("System ScheduledSoundPlayer component unavailable in this environment; audible/offline engine playback requires manual verification.")
        }
        let engine = AVAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate:44_100,channels:1)!
        let nodes = (0..<12).map { _ in AVAudioPlayerNode() }
        for node in nodes { engine.attach(node); engine.connect(node,to:engine.mainMixerNode,format:format) }
        try engine.enableManualRenderingMode(.offline,format:format,maximumFrameCount:1024)
        try engine.start(); defer { engine.stop() }
        let result = AVAudioPCMBuffer(pcmFormat:engine.manualRenderingFormat,frameCapacity:1024)!
        func render(_ count: Int) throws -> Double {
            var energy = 0.0
            for _ in 0..<count {
                let status = try engine.renderOffline(1024,to:result)
                XCTAssertEqual(status,.success)
                for i in 0..<Int(result.frameLength) { energy += Double(abs(result.floatChannelData![0][i])) }
            }
            return energy
        }
        for name in buffers.keys.sorted() {
            nodes[0].stop(); nodes[0].scheduleBuffer(buffers[name]!); nodes[0].play()
            XCTAssertGreaterThan(try render(80),0.01,name)
        }
        nodes.forEach { $0.stop() }
        for (index,node) in nodes.enumerated() {
            node.volume = 0.04
            node.scheduleBuffer(buffers[ErikaSoundKind.strike.filenames[index]]!); node.play()
        }
        XCTAssertGreaterThan(try render(20),0.01)
    }
}
