import XCTest
import SwiftUI
import AppKit
@testable import PlatenMac

final class LightingMotionTests: XCTestCase {
    private func update(_ cause: CaretUpdateCause, _ time: Double, x: CGFloat, y: CGFloat = 8, id: UUID) -> CaretUpdate {
        CaretUpdate(position: CaretPosition(x: x, y: y, utf16Index: 0), documentID: id, cause: cause, timestamp: time)
    }
    func testSingleEditsSmoothButFastTypingAndBulkSnap() {
        var motion = CarriageMotionPolicy()
        let id = UUID()
        XCTAssertEqual(motion.duration(for: update(.document, 0, x: 5, id: id), reduceMotion: false), 0)
        XCTAssertEqual(motion.duration(for: update(.typing, 1, x: 15, id: id), reduceMotion: false), 0.050)
        XCTAssertEqual(motion.duration(for: update(.typing, 1.02, x: 25, id: id), reduceMotion: false), 0)
        XCTAssertEqual(motion.duration(for: update(.deletion, 2, x: 15, id: id), reduceMotion: false), 0.040)
        XCTAssertEqual(motion.duration(for: update(.lineBreak, 3, x: 5, y: 30, id: id), reduceMotion: false), 0.220)
        XCTAssertEqual(motion.duration(for: update(.bulkEdit, 4, x: 400, id: id), reduceMotion: false), 0)
        XCTAssertEqual(motion.duration(for: update(.burst, 5, x: 500, id: id), reduceMotion: false), 0)
    }
    func testWrapNavigationDocumentResizeAndReduceMotion() {
        var motion = CarriageMotionPolicy()
        let id = UUID()
        _ = motion.duration(for: update(.document, 0, x: 450, id: id), reduceMotion: false)
        XCTAssertEqual(motion.duration(for: update(.typing, 1, x: 5, y: 30, id: id), reduceMotion: false), 0.200)
        XCTAssertEqual(motion.duration(for: update(.navigation, 2, x: 30, y: 30, id: id), reduceMotion: false), 0.035)
        XCTAssertEqual(motion.duration(for: update(.navigation, 3, x: 500, id: id), reduceMotion: false), 0)
        XCTAssertEqual(motion.duration(for: update(.viewport, 4, x: 100, id: id), reduceMotion: false), 0)
        XCTAssertEqual(motion.duration(for: update(.document, 5, x: 5, id: UUID()), reduceMotion: false), 0)
        for cause in [CaretUpdateCause.typing, .lineBreak, .deletion, .navigation, .bulkEdit, .burst, .viewport, .document] {
            XCTAssertEqual(motion.duration(for: update(cause, 10, x: 50, id: id), reduceMotion: true), 0)
        }
    }
    func testViewportReportsDoNotMakeNormalTypingLookLikeABurst() {
        var motion = CarriageMotionPolicy()
        let id = UUID()
        _ = motion.duration(for: update(.document, 0, x: 5, id: id), reduceMotion: false)
        _ = motion.duration(for: update(.typing, 1, x: 15, id: id), reduceMotion: false)
        _ = motion.duration(for: update(.viewport, 1.49, x: 15, id: id), reduceMotion: false)
        XCTAssertEqual(motion.duration(for: update(.typing, 1.5, x: 25, id: id), reduceMotion: false), 0.05)
    }
    func testReportBatchUsesLatestSemanticCauseAndDoesNotAccumulateAnimationSteps() {
        var batch = CaretReportBatch()
        batch.noteTextChange(); batch.noteSelection(); batch.noteEdit(.typing)
        XCTAssertEqual(batch.take(), .typing)
        XCTAssertEqual(batch.take(), .viewport)
        for _ in 0..<250 { batch.noteTextChange(); batch.noteEdit(.typing) }
        XCTAssertEqual(batch.take(), .burst)
        batch.noteTextChange()
        XCTAssertEqual(batch.take(), .bulkEdit)
        batch.noteEdit(.bulkEdit); batch.noteSelection()
        XCTAssertEqual(batch.take(), .bulkEdit)
        batch.noteTextChange(); batch.noteEdit(.typing); batch.noteDocument()
        XCTAssertEqual(batch.take(), .document)
    }
    func testWritingLightMaintainsNominalTextContrastAtEveryBrightness() {
        for theme in Theme.allCases {
            for color in LightColor.allCases {
                let maximum = LightReadability.maximumOpacity(theme: theme, color: color)
                XCTAssertTrue((0...1).contains(maximum))
                for step in 0...20 {
                    let alpha = maximum * Double(step) / 20
                    let background = color.writingRGB.blended(over: LightReadability.surface(for: theme), alpha: alpha)
                    XCTAssertGreaterThanOrEqual(LightRGB(theme.palette.text).contrast(with: background), 4.5 - 0.00001)
                }
            }
        }
        XCTAssertLessThan(LightReadability.maximumOpacity(theme: .classic, color: .warm), 0.5)
        XCTAssertLessThan(LightColor.red.writingRGB.red, LightColor.red.rgb.0)
        XCTAssertEqual(LightColor.red.rgb.0, 1, "Splash RGB stays unchanged")
    }
    func testLightingZeroBrightnessAndAllParametersSurviveSettingsReload() {
        let preferences = MemoryAppearancePreferences()
        let store = ThemeStore(defaults: preferences)
        store.theme = .gothicRomance
        store.lighting = Lighting(color: .red, brightness: 0, width: 1.4, followsCarriage: false)
        let restored = ThemeStore(defaults: preferences)
        XCTAssertEqual(restored.lighting, store.lighting)
        XCTAssertEqual(restored.lighting.brightness, 0)
        restored.lighting = Lighting(color: .warm, brightness: 0.75, width: 0.7, followsCarriage: true)
        XCTAssertEqual(ThemeStore(defaults: preferences).lighting, restored.lighting)
    }
    func testExistingAppearancePayloadRemainsCompatible() {
        let preferences = MemoryAppearancePreferences()
        let json = #"{"selected":"gothicRomance","classic":{"color":"warm","brightness":0.5,"width":1,"followsCarriage":true},"gothic":{"color":"burgundy","brightness":0.65,"width":1.2,"followsCarriage":false}}"#
        preferences.set(Data(json.utf8), forKey: ThemeStore.storageKey)
        let store = ThemeStore(defaults: preferences)
        XCTAssertEqual(store.theme, .gothicRomance)
        XCTAssertEqual(store.lighting, Lighting(color: .burgundy, brightness: 0.65, width: 1.2, followsCarriage: false))
    }
    func testLightSourceUsesSameCarriageCoordinateAndFixedModeStaysParked() {
        for size in [CGSize(width: 1280, height: 900), CGSize(width: 680, height: 620)] {
            let layout = EditorLayout(size: size)
            let moving = CarriageGeometry.position(caretX: 1000, editorOriginX: layout.carriageX - 10, windowWidth: size.width)
            XCTAssertLessThanOrEqual(moving, size.width - 96)
            XCTAssertEqual(WritingNightlightView.sourceX(lighting: Lighting(color: .red), carriageX: moving, parkedX: layout.carriageX), moving)
            XCTAssertEqual(WritingNightlightView.sourceX(lighting: Lighting(color: .red, followsCarriage: false), carriageX: moving, parkedX: layout.carriageX), layout.carriageX)
            XCTAssertEqual(layout.railY, size.height * 0.88)
            XCTAssertLessThan(layout.inputY + layout.editorHeight, layout.railY - 60)
        }
    }
    @MainActor private func attached() -> (WritingEditorController, NSWindow) {
        _ = NSApplication.shared
        let controller = WritingEditorController(buffer: EditorBuffer())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 50), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = controller.scrollView
        controller.textView.setFrameSize(NSSize(width: 300, height: 50))
        window.makeFirstResponder(controller.textView)
        return (controller, window)
    }
    @MainActor func testNativeSingleKeyDeletionEnterAndMouseSelectionCauses() async throws {
        let (controller, window) = attached()
        defer { window.contentView = nil }
        var updates: [CaretUpdate] = []
        controller.onCaretUpdate = { updates.append($0) }
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(updates.first?.cause, .document)
        updates.removeAll()
        controller.textView.insertText("a", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(updates.first?.cause, .typing)
        XCTAssertEqual(updates.first?.position.utf16Index, 1)
        updates.removeAll()
        controller.textView.deleteBackward(nil)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(updates.first?.cause, .deletion)
        XCTAssertEqual(updates.first?.position.utf16Index, 0)
        updates.removeAll()
        controller.textView.insertNewline(nil)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(updates.first?.cause, .lineBreak)
        updates.removeAll()
        controller.textView.setSelectedRange(NSRange(location: 0, length: 0))
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(updates.first?.cause, .navigation)
    }
    @MainActor func testRapidNativeInputAndBulkPastePublishOnlyLatestTarget() async throws {
        let (controller, window) = attached()
        defer { window.contentView = nil }
        var updates: [CaretUpdate] = []
        controller.onCaretUpdate = { updates.append($0) }
        try await Task.sleep(for: .milliseconds(30))
        updates.removeAll()
        for _ in 0..<250 { controller.textView.insertText("ж", replacementRange: NSRange(location: NSNotFound, length: 0)) }
        try await Task.sleep(for: .milliseconds(30))
        let burst = updates.filter { $0.cause.isEdit }
        XCTAssertEqual(burst.count, 1)
        XCTAssertEqual(burst.first?.cause, .burst)
        XCTAssertEqual(burst.first?.position.utf16Index, 250)
        updates.removeAll()
        controller.textView.insertText(String(repeating: "paste ", count: 500), replacementRange: NSRange(location: NSNotFound, length: 0))
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(updates.filter { $0.cause.isEdit }.count, 1)
        XCTAssertEqual(updates.first?.cause, .bulkEdit)
        XCTAssertEqual(updates.first?.position.utf16Index, 3250)
    }
    @MainActor func testDocumentSwitchDiscardsOldMotionEvenBeforeQueuedReport() async throws {
        let (controller, window) = attached()
        defer { window.contentView = nil }
        try await Task.sleep(for: .milliseconds(30))
        var updates: [CaretUpdate] = []
        controller.onCaretUpdate = { updates.append($0) }
        controller.textView.insertText("a", replacementRange: NSRange(location: NSNotFound, length: 0))
        let next = EditorBuffer(text: "New letter")
        next.selection = NSRange(location: 3, length: 0)
        controller.synchronize(next)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertFalse(updates.isEmpty)
        XCTAssertTrue(updates.allSatisfy { $0.documentID == next.documentID && $0.position.utf16Index == 3 })
        XCTAssertEqual(updates.first?.cause, .document)
    }
    @MainActor private func lightSnapshot(enabled: Bool, brightness: Double = 1, follows: Bool = true) async throws -> NSBitmapImageRep {
        _ = NSApplication.shared
        let size = CGSize(width: 680, height: 620)
        let content = ZStack {
            PaperSurface()
            WritingNightlightView(theme: .gothicRomance, lighting: Lighting(color: .red, brightness: brightness, followsCarriage: follows), enabled: enabled, layout: EditorLayout(size: size), carriageX: 500)
        }.environment(\.platenTheme, .gothicRomance).frame(width: size.width, height: size.height)
        let host = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(30))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return bitmap
    }
    @MainActor func testDisabledAndZeroBrightnessDoNotAlterPaperPixels() async throws {
        let off = try await lightSnapshot(enabled: false)
        let zero = try await lightSnapshot(enabled: true, brightness: 0)
        for point in [(112, 500), (500, 500), (330, 200)] {
            let a = try XCTUnwrap(off.colorAt(x: point.0, y: point.1)).usingColorSpace(.sRGB)!
            let b = try XCTUnwrap(zero.colorAt(x: point.0, y: point.1)).usingColorSpace(.sRGB)!
            XCTAssertEqual(a.redComponent, b.redComponent, accuracy: 0.001)
            XCTAssertEqual(a.greenComponent, b.greenComponent, accuracy: 0.001)
            XCTAssertEqual(a.blueComponent, b.blueComponent, accuracy: 0.001)
        }
    }
    @MainActor func testRenderedLightFollowsCarriageOrStaysAtParkedSource() async throws {
        let moving = try await lightSnapshot(enabled: true)
        let fixed = try await lightSnapshot(enabled: true, follows: false)
        // Native bitmap origin is at its upper edge; the source is railY - 30.
        let scaleX = Double(moving.pixelsWide) / 680
        let scaleY = Double(moving.pixelsHigh) / 620
        let y = Int(505 * scaleY), atCarriage = Int(500 * scaleX), atPark = Int(112 * scaleX)
        let movingAtCarriage = try XCTUnwrap(moving.colorAt(x: atCarriage, y: y)).redComponent
        let movingAtPark = try XCTUnwrap(moving.colorAt(x: atPark, y: y)).redComponent
        let fixedAtCarriage = try XCTUnwrap(fixed.colorAt(x: atCarriage, y: y)).redComponent
        let fixedAtPark = try XCTUnwrap(fixed.colorAt(x: atPark, y: y)).redComponent
        XCTAssertGreaterThan(movingAtCarriage, movingAtPark + 0.05)
        XCTAssertGreaterThan(fixedAtPark, fixedAtCarriage + 0.05)
    }
    @MainActor func testHostedEditorSettlesAfterInputWithoutRenderFeedbackLoop() async throws {
        _ = NSApplication.shared
        let buffer = EditorBuffer()
        let host = NSHostingView(rootView: EditorView(previewLight: true, appearance: ThemeStore(defaults: MemoryAppearancePreferences()), buffer: buffer).frame(width: 680, height: 620))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        let textView = try XCTUnwrap(window.firstResponder as? WritingTextView)
        let controller = try XCTUnwrap(textView.delegate as? WritingEditorController)
        let idle = controller.reportGeneration
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertLessThanOrEqual(controller.reportGeneration - idle, 2, "Idle cursor reports must not recursively invalidate SwiftUI")
        textView.insertText("a", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await Task.sleep(for: .milliseconds(150))
        let typed = controller.reportGeneration
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertLessThanOrEqual(controller.reportGeneration - typed, 2)
        XCTAssertEqual(buffer.text, "a")
    }

}
