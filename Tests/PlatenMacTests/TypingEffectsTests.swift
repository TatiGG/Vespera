import XCTest
import AppKit
@testable import PlatenMac

final class TypingEffectsTests: XCTestCase {
    private let document = UUID()
    private func event(_ cause: CaretUpdateCause, time: Double, document: UUID? = nil) -> CaretUpdate {
        CaretUpdate(position:CaretPosition(x:20,y:8,utf16Index:1),documentID:document ?? self.document,cause:cause,timestamp:time)
    }
    func testOnlySemanticSingleEditsTriggerEffectsAndRapidEditsDoNotQueue() {
        var policy = TypingEffectPolicy()
        XCTAssertFalse(policy.accepts(event(.document,time:0),reduceMotion:false))
        XCTAssertTrue(policy.accepts(event(.typing,time:1),reduceMotion:false))
        for cause in [CaretUpdateCause.viewport,.navigation,.bulkEdit,.burst,.document] {
            XCTAssertFalse(policy.accepts(event(cause,time:2),reduceMotion:false))
        }
        XCTAssertTrue(policy.accepts(event(.typing,time:3),reduceMotion:false))
        for i in 1...1000 { XCTAssertFalse(policy.accepts(event(.typing,time:3+Double(i)/1000),reduceMotion:false)) }
        XCTAssertTrue(policy.accepts(event(.lineBreak,time:5),reduceMotion:false))
        XCTAssertTrue(policy.accepts(event(.deletion,time:6),reduceMotion:false))
        XCTAssertFalse(policy.accepts(event(.typing,time:7),reduceMotion:true))
        XCTAssertFalse(policy.accepts(event(.typing,time:8,document:UUID()),reduceMotion:false))
    }
    func testInkRangeUsesWholeGraphemeAndRejectsSelectionOrComposition() {
        for text in ["Я","A","👩🏽‍💻","е\u{301}"] {
            XCTAssertEqual(InkImpression.range(in:text,selection:NSRange(location:(text as NSString).length,length:0),marked:false),NSRange(location:0,length:(text as NSString).length))
        }
        XCTAssertNil(InkImpression.range(in:"Я",selection:NSRange(location:0,length:1),marked:false))
        XCTAssertNil(InkImpression.range(in:"Я",selection:NSRange(location:1,length:0),marked:true))
        XCTAssertNil(InkImpression.range(in:"",selection:NSRange(location:0,length:0),marked:false))
        XCTAssertNil(InkImpression.range(in:"👩🏽‍💻",selection:NSRange(location:2,length:0),marked:false))
        XCTAssertEqual(InkImpression.strength(age:0),1)
        XCTAssertEqual(InkImpression.strength(age:0.2),0)
    }
    func testSettingsPersistIndependentlyAndOldAtmospherePayloadStillLoads() throws {
        let preferences = MemoryAppearancePreferences()
        preferences.set(Data(#"{"rosesAnimated":false,"movement":"normal"}"#.utf8),forKey:AtmosphereSettings.storageKey)
        let store = ThemeStore(defaults:preferences)
        XCTAssertFalse(store.atmosphere.rosesAnimated)
        XCTAssertEqual(store.atmosphere.movement,.normal)
        XCTAssertTrue(store.atmosphere.inkImpression)
        XCTAssertTrue(store.atmosphere.mechanismResponse)
        XCTAssertTrue(store.atmosphere.carriageGlow)
        store.atmosphere.inkImpression = false
        store.atmosphere.mechanismResponse = false
        store.atmosphere.carriageGlow = false
        let restored = ThemeStore(defaults:preferences)
        XCTAssertFalse(restored.atmosphere.inkImpression)
        XCTAssertFalse(restored.atmosphere.mechanismResponse)
        XCTAssertFalse(restored.atmosphere.carriageGlow)
        XCTAssertFalse(restored.atmosphere.rosesAnimated)
        XCTAssertEqual(restored.atmosphere.movement,.normal)
    }
    @MainActor func testMechanismPulseExpiresAndViewportDoesNotRetriggerIt() async throws {
        let feedback = TypingFeedbackController()
        let settings = AtmosphereSettings()
        feedback.handle(event(.document,time:0),settings:settings,reduceMotion:false,enabled:true)
        feedback.handle(event(.typing,time:1),settings:settings,reduceMotion:false,enabled:true)
        XCTAssertEqual(feedback.strength,1)
        feedback.handle(event(.viewport,time:1.01),settings:settings,reduceMotion:false,enabled:true)
        XCTAssertEqual(feedback.strength,1)
        XCTAssertEqual(feedback.pulses,1)
        try await Task.sleep(for:.milliseconds(250))
        XCTAssertEqual(feedback.strength,0)
        feedback.handle(event(.typing,time:2),settings:settings,reduceMotion:false,enabled:true)
        feedback.handle(event(.bulkEdit,time:2.01),settings:settings,reduceMotion:false,enabled:true)
        XCTAssertEqual(feedback.strength,0)
        feedback.handle(event(.typing,time:3),settings:settings,reduceMotion:true,enabled:true)
        XCTAssertEqual(feedback.strength,0)
    }
    @MainActor func testMechanismAndGlowCanBeDisabledIndependently() {
        for (mechanism,glow) in [(false,false),(true,false),(false,true)] {
            let feedback = TypingFeedbackController()
            let settings = AtmosphereSettings(mechanismResponse:mechanism,carriageGlow:glow)
            feedback.handle(event(.document,time:0),settings:settings,reduceMotion:false,enabled:true)
            feedback.handle(event(.typing,time:1),settings:settings,reduceMotion:false,enabled:true)
            XCTAssertEqual(feedback.strength,mechanism || glow ? 1 : 0)
            feedback.stop()
            XCTAssertEqual(feedback.strength,0)
        }
    }
    @MainActor private func attached() async throws -> (WritingEditorController,NSWindow) {
        _ = NSApplication.shared
        let controller = WritingEditorController(buffer:EditorBuffer())
        controller.applyTheme(.gothicRomance,enabled:true)
        controller.configureTypingEffects(AtmosphereSettings(),reduceMotion:false)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:400,height:72),styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = controller.scrollView
        window.makeFirstResponder(controller.textView)
        controller.scrollView.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(40))
        return (controller,window)
    }
    @MainActor func testInkAppearsImmediatelyThenExpiresWithoutChangingTextUndoOrSelection() async throws {
        let (controller,window) = try await attached(); defer { window.contentView = nil }
        let text = controller.textView
        text.insertText("Я",replacementRange:NSRange(location:NSNotFound,length:0))
        text.breakUndoCoalescing()
        XCTAssertEqual(controller.buffer.text,"Я")
        try await Task.sleep(for:.milliseconds(30))
        let manager = try XCTUnwrap(text.layoutManager as? LetterInkLayoutManager)
        XCTAssertNotNil(manager.impression)
        XCTAssertEqual(manager.impression?.range,NSRange(location:0,length:1))
        let selection = text.selectedRange()
        let bytes = text.textStorage?.string
        try await Task.sleep(for:.milliseconds(250))
        XCTAssertNil(manager.impression)
        XCTAssertEqual(text.textStorage?.string,bytes)
        XCTAssertEqual(text.selectedRange(),selection)
        text.undo(nil)
        XCTAssertTrue(controller.buffer.text.isEmpty)
        try await Task.sleep(for:.milliseconds(30))
        XCTAssertNil(manager.impression)
        text.redo(nil)
        try await Task.sleep(for:.milliseconds(30))
        XCTAssertNil(manager.impression)
        XCTAssertEqual(controller.buffer.text,"Я")
    }
    @MainActor func testBulkInsertNavigationAndDocumentSwitchDoNotStartInkEffects() async throws {
        let (controller,window) = try await attached(); defer { window.contentView = nil }
        let text = controller.textView
        let value = String(repeating:"Русский English 👩🏽‍💻\n",count:80)
        text.insertText(value,replacementRange:NSRange(location:NSNotFound,length:0))
        try await Task.sleep(for:.milliseconds(40))
        XCTAssertEqual(controller.inkPulses,0)
        text.moveToBeginningOfDocument(nil)
        try await Task.sleep(for:.milliseconds(20))
        XCTAssertEqual(controller.inkPulses,0)
        controller.load(EditorBuffer(text:"Другой документ"))
        try await Task.sleep(for:.milliseconds(20))
        XCTAssertEqual(controller.inkPulses,0)
        XCTAssertNil((text.layoutManager as? LetterInkLayoutManager)?.impression)
    }
    @MainActor func testRapidNativeTypingIsCoalescedAndNeverQueuesInkPulses() async throws {
        let (controller,window) = try await attached(); defer { window.contentView = nil }
        for _ in 0..<500 { controller.textView.insertText("Я",replacementRange:NSRange(location:NSNotFound,length:0)) }
        XCTAssertEqual(controller.buffer.text,String(repeating:"Я",count:500))
        try await Task.sleep(for:.milliseconds(40))
        XCTAssertEqual(controller.inkPulses,0)
        XCTAssertNil((controller.textView.layoutManager as? LetterInkLayoutManager)?.impression)
    }
    @MainActor func testInkPassChangesOnlyDisplayPixelsAndLeavesStorageUntouched() async throws {
        let (controller,window) = try await attached(); defer { window.contentView = nil }
        controller.buffer.text = "Я"
        controller.synchronize(controller.buffer)
        let view = controller.textView
        let manager = try XCTUnwrap(view.layoutManager as? LetterInkLayoutManager)
        let original = NSAttributedString(attributedString:try XCTUnwrap(view.textStorage))
        func snapshot() throws -> NSBitmapImageRep {
            let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in:NSRect(x:0,y:0,width:60,height:45)))
            view.cacheDisplay(in:NSRect(x:0,y:0,width:60,height:45),to:image)
            return image
        }
        let off = try snapshot()
        manager.impression = InkImpression(range:NSRange(location:0,length:1),strength:1)
        let on = try snapshot()
        var differences = 0
        for x in 2..<min(45,on.pixelsWide) {
            for y in 2..<min(45,on.pixelsHigh) {
                if on.colorAt(x:x,y:y) != off.colorAt(x:x,y:y) { differences += 1 }
            }
        }
        XCTAssertGreaterThan(differences,0)
        XCTAssertEqual(view.textStorage,original)
        manager.impression = nil
    }
    @MainActor func testIMEIsUnmodifiedAndReducedMotionOrDisabledInkPreventsImpressions() async throws {
        let (controller,window) = try await attached(); defer { window.contentView = nil }
        let text = controller.textView
        text.setMarkedText("にほん",selectedRange:NSRange(location:3,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
        try await Task.sleep(for:.milliseconds(25))
        XCTAssertTrue(text.hasMarkedText())
        XCTAssertNil((text.layoutManager as? LetterInkLayoutManager)?.impression)
        text.insertText("日本",replacementRange:text.markedRange())
        XCTAssertEqual(controller.buffer.text,"日本")
        controller.configureTypingEffects(AtmosphereSettings(),reduceMotion:true)
        text.insertText("Я",replacementRange:NSRange(location:NSNotFound,length:0))
        try await Task.sleep(for:.milliseconds(25))
        XCTAssertNil((text.layoutManager as? LetterInkLayoutManager)?.impression)
        controller.configureTypingEffects(AtmosphereSettings(inkImpression:false),reduceMotion:false)
        text.insertText("A",replacementRange:NSRange(location:NSNotFound,length:0))
        try await Task.sleep(for:.milliseconds(25))
        XCTAssertNil((text.layoutManager as? LetterInkLayoutManager)?.impression)
        XCTAssertEqual(controller.buffer.text,"日本ЯA")
    }
}
