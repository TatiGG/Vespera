import XCTest
import AppKit
import SwiftUI
@testable import PlatenMac

final class LetterAppearanceTests: XCTestCase {
    func testEveryPaperAndInkRemainsReadableAtMinimumIntensityAndWear() {
        for paper in PaperStyle.allCases {
            for ink in InkColor.allCases {
                for intensity in [0.4, 0.7, 1.0] {
                    let settings = LetterAppearance(paperStyle: paper, inkColor: ink, inkIntensity: intensity)
                    for index in 0..<30 {
                        XCTAssertGreaterThanOrEqual(settings.ink(atUTF16: index).contrast(with: paper.base), 5.5, "\(paper) / \(ink)")
                    }
                }
            }
        }
    }
    func testWearIsDeterministicSubtleAndHasNoTransparency() {
        let appearance = LetterAppearance(paperStyle: .cream, inkColor: .black)
        let samples = (0..<20).map { appearance.ink(atUTF16: $0) }
        XCTAssertEqual(samples, (0..<20).map { appearance.ink(atUTF16: $0) })
        XCTAssertNotEqual(samples[0], samples[1])
        XCTAssertLessThan((samples.map(\.luminance).max() ?? 0) - (samples.map(\.luminance).min() ?? 0), 0.04)
        XCTAssertTrue(samples.allSatisfy { $0.native.alphaComponent == 1 })
    }
    func testIntensityAndAgingAreClamped() {
        XCTAssertEqual(LetterAppearance(inkIntensity: -.infinity, agingIntensity: .nan).validated().inkIntensity, 1)
        XCTAssertEqual(LetterAppearance(inkIntensity: -1, agingIntensity: 8).validated().inkIntensity, 0.4)
        XCTAssertEqual(LetterAppearance(inkIntensity: 4, agingIntensity: -1).validated().agingIntensity, 0)
        XCTAssertEqual(LetterAppearance(agingIntensity: 8).validated().agingIntensity, 1)
    }
    func testSearchFindsPaperAndInkControls() {
        for query in ["Бумага и чернила", "пергамент", "золотистый", "старение", "интенсивность"] { XCTAssertTrue(LetterAppearanceControls.matches(query)) }
        XCTAssertFalse(LetterAppearanceControls.matches("несуществующая настройка"))
    }
    @MainActor func testAppearanceInstallsWithDocumentWithoutTouchingText() async throws {
        _ = NSApplication.shared
        let buffer = EditorBuffer(text: "Письмо / Letter")
        let host = NSHostingView(rootView: EditorView(appearance: ThemeStore(defaults: MemoryAppearancePreferences()), buffer: buffer, letterAppearance: LetterAppearance(paperStyle: .parchment)).frame(width: 680, height: 620))
        let window = NSWindow(contentRect: NSRect(x:0,y:0,width:680,height:620), styleMask:[.titled], backing:.buffered, defer:false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        let view = try XCTUnwrap(window.firstResponder as? WritingTextView)
        let manager = try XCTUnwrap(view.layoutManager as? LetterInkLayoutManager)
        XCTAssertEqual(manager.letterAppearance?.paperStyle, .parchment)
        buffer.letterAppearance = LetterAppearance(paperStyle: .cream, frameStyle: .roses)
        buffer.documentID = UUID()
        buffer.text = "Другой документ / Another document"
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(manager.letterAppearance?.paperStyle, .cream)
        XCTAssertEqual(manager.letterAppearance?.frameStyle, .roses)
        XCTAssertEqual(view.string, "Другой документ / Another document")
        XCTAssertEqual(buffer.text, view.string)
    }
    @MainActor private func attached(_ text: String) -> (WritingEditorController, NSWindow) {
        _ = NSApplication.shared
        let controller = WritingEditorController(buffer: EditorBuffer(text: text))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 72), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = controller.scrollView
        controller.scrollView.layoutSubtreeIfNeeded()
        window.makeFirstResponder(controller.textView)
        return (controller, window)
    }
    @MainActor func testAppearanceChangesKeepTextSelectionCaretAndUndo() throws {
        let text = "Привет Hello 👩🏽‍💻 е\u{301}\nПисьмо"
        let (controller, window) = attached(text)
        defer { window.contentView = nil }
        let view = controller.textView
        view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        view.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        view.breakUndoCoalescing()
        let selection = view.selectedRange()
        let caret = try XCTUnwrap(view.caretPosition())
        for paper in PaperStyle.allCases {
            controller.applyTheme(.gothicRomance, enabled: true, letterAppearance: LetterAppearance(paperStyle: paper, inkColor: .red))
            XCTAssertEqual(view.string, text + "!")
            XCTAssertEqual(controller.buffer.text, text + "!")
            XCTAssertEqual(view.selectedRange(), selection)
            XCTAssertEqual(view.caretPosition(), caret)
            XCTAssertTrue(view.undoManager?.canUndo ?? false)
        }
        view.undo(nil)
        XCTAssertEqual(view.string, text)
        view.redo(nil)
        XCTAssertEqual(view.string, text + "!")
        controller.applyTheme(.gothicRomance, enabled: true)
        XCTAssertNil((view.layoutManager as? LetterInkLayoutManager)?.letterAppearance)
    }
    @MainActor func testChangingPaperPreservesMarkedIMEText() {
        let (controller, window) = attached("")
        defer { window.contentView = nil }
        let view = controller.textView
        view.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let selection = view.selectedRange(), marked = view.markedRange(), text = view.string
        controller.applyTheme(.gothicRomance, enabled: true, letterAppearance: LetterAppearance(paperStyle: .parchment))
        XCTAssertTrue(view.hasMarkedText())
        XCTAssertEqual(view.markedRange(), marked)
        XCTAssertEqual(view.selectedRange(), selection)
        XCTAssertEqual(view.string, text)
        view.insertText("日本", replacementRange: marked)
        XCTAssertEqual(controller.buffer.text, "日本")
    }
    @MainActor func testInkIsOnlyTemporaryDisplayAndHandlesUnicodeAndLongText() throws {
        let text = String(repeating: "Русский English 👩🏽‍💻 е\u{301}\n", count: 500)
        let (controller, window) = attached(text)
        defer { window.contentView = nil }
        let manager = try XCTUnwrap(controller.textView.layoutManager as? LetterInkLayoutManager)
        controller.applyTheme(.gothicRomance, enabled: true, letterAppearance: LetterAppearance(paperStyle: .cream))
        let view = controller.textView
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: NSRect(x: 0,y: 0,width: 400,height: 72)))
        view.cacheDisplay(in: NSRect(x: 0,y: 0,width: 400,height: 72), to: bitmap)
        XCTAssertEqual(controller.buffer.text, text)
        XCTAssertEqual(view.string, text)
        XCTAssertNotNil(manager.temporaryAttribute(.foregroundColor, atCharacterIndex: 0, effectiveRange: nil))
        XCTAssertNil(manager.temporaryAttribute(.foregroundColor, atCharacterIndex: (text as NSString).length-2, effectiveRange: nil), "Only visible glyphs are styled")
        XCTAssertEqual(view.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, LetterAppearance(paperStyle: .cream).ink().native)
    }
}
