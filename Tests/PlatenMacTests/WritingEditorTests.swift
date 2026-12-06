import XCTest
import AppKit
@testable import PlatenMac

final class WritingEditorTests: XCTestCase {
    @MainActor private func attached(_ text: String = "", width: CGFloat = 400) -> (WritingEditorController, NSWindow) {
        _ = NSApplication.shared
        let controller = WritingEditorController(buffer: EditorBuffer(text: text))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 72), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = controller.scrollView
        controller.scrollView.frame = NSRect(x: 0, y: 0, width: width, height: 72)
        controller.textView.setFrameSize(NSSize(width: width, height: 72))
        window.makeFirstResponder(controller.textView)
        controller.scrollView.layoutSubtreeIfNeeded()
        return (controller, window)
    }
    @MainActor private func edit(_ view: WritingTextView, _ text: String) {
        view.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        view.breakUndoCoalescing()
    }

    @MainActor func testRussianEnglishUnicodeAndCursorMovement() throws {
        let (controller, window) = attached()
        defer { window.contentView = nil }
        let view = controller.textView
        let start = try XCTUnwrap(view.caretPosition())
        edit(view, "Привет Hello 👩🏽‍💻 е\u{301}")
        let end = try XCTUnwrap(view.caretPosition())
        XCTAssertEqual(controller.buffer.text, "Привет Hello 👩🏽‍💻 е\u{301}")
        XCTAssertEqual(end.utf16Index, (view.string as NSString).length)
        XCTAssertGreaterThan(end.x, start.x)
        view.deleteBackward(nil)
        XCTAssertFalse(view.string.hasSuffix("е\u{301}"))
        view.moveToBeginningOfDocument(nil)
        XCTAssertEqual(view.caretPosition()?.utf16Index, 0)
        XCTAssertEqual(try XCTUnwrap(view.caretPosition()).x, start.x, accuracy: 1)
        view.moveRight(nil)
        XCTAssertGreaterThan(try XCTUnwrap(view.caretPosition()).x, start.x)
        view.deleteForward(nil)
        XCTAssertEqual(controller.buffer.text, view.string)
    }
    @MainActor func testNewlineAndSoftWrapUseActualLayout() throws {
        let (controller, window) = attached(width: 180)
        defer { window.contentView = nil }
        let view = controller.textView
        let start = try XCTUnwrap(view.caretPosition())
        edit(view, "Hello")
        let firstLine = try XCTUnwrap(view.caretPosition())
        view.insertNewline(nil)
        let newline = try XCTUnwrap(view.caretPosition())
        XCTAssertEqual(newline.x, start.x, accuracy: 1)
        XCTAssertGreaterThan(newline.y, firstLine.y)
        edit(view, String(repeating: "слово ", count: 12))
        let wrapped = try XCTUnwrap(view.caretPosition())
        XCTAssertGreaterThan(wrapped.y, newline.y + 15)
        XCTAssertLessThan(wrapped.x, 180)
        view.moveToBeginningOfLine(nil)
        XCTAssertEqual(try XCTUnwrap(view.caretPosition()).x, start.x, accuracy: 1)
    }
    @MainActor func testSelectionReplacementAndUndoRedo() {
        let (controller, window) = attached("Письмо Hello")
        defer { window.contentView = nil }
        let view = controller.textView
        view.setSelectedRange(NSRange(location: 7, length: 5))
        edit(view, "мир 🌙\nSecond line")
        XCTAssertEqual(controller.buffer.text, "Письмо мир 🌙\nSecond line")
        XCTAssertTrue(view.undoManager?.canUndo == true)
        view.undoManager?.undo()
        XCTAssertEqual(controller.buffer.text, "Письмо Hello")
        view.undoManager?.redo()
        XCTAssertEqual(controller.buffer.text, "Письмо мир 🌙\nSecond line")
        view.selectAll(nil)
        XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: (view.string as NSString).length))
    }
    @MainActor func testAppKitClipboardTransfer() throws {
        let (controller, window) = attached("Hello Привет")
        defer { window.contentView = nil }
        let view = controller.textView
        var soundEvents: [TypewriterEditAction] = []
        view.soundEditOccurred = { soundEvents.append($0) }
        let clipboard = NSPasteboard.withUniqueName()
        clipboard.declareTypes([.string], owner: nil)
        defer { clipboard.releaseGlobally() }
        try XCTSkipIf(!clipboard.setString("Clipboard probe", forType: .string) || clipboard.string(forType: .string) != "Clipboard probe", "Named AppKit pasteboard service is unavailable to the test host; real Copy/Paste requires manual verification.")
        clipboard.clearContents()
        clipboard.declareTypes([.string], owner: nil)
        view.selectAll(nil)
        XCTAssertTrue(view.writeSelection(to: clipboard, types: [.string]))
        XCTAssertEqual(clipboard.string(forType: .string), "Hello Привет")
        view.moveToEndOfDocument(nil)
        XCTAssertTrue(view.readSelection(from: clipboard))
        XCTAssertEqual(view.string, "Hello ПриветHello Привет")
        XCTAssertEqual(controller.buffer.text, view.string)
        clipboard.clearContents()
        XCTAssertTrue(clipboard.setString("x", forType: .string))
        XCTAssertTrue(view.readSelection(from: clipboard))
        XCTAssertEqual(controller.buffer.text, "Hello ПриветHello Приветx")
        XCTAssertTrue(soundEvents.isEmpty, "Even a single pasted character must be silent")
    }
    @MainActor func testResponderUndoRedoCommands() {
        let (controller, window) = attached("Hello")
        defer { window.contentView = nil }
        let view = controller.textView
        view.moveToEndOfDocument(nil)
        edit(view, " Привет")
        XCTAssertTrue(NSApp.sendAction(#selector(WritingTextView.undo(_:)), to: view, from: nil))
        XCTAssertEqual(controller.buffer.text, "Hello")
        XCTAssertTrue(NSApp.sendAction(#selector(WritingTextView.redo(_:)), to: view, from: nil))
        XCTAssertEqual(controller.buffer.text, "Hello Привет")
    }
    @MainActor func testBackwardSelectionAndBackspaceUpdateActualCaret() throws {
        let (controller, window) = attached("ABCDE")
        defer { window.contentView = nil }
        let view = controller.textView
        view.moveToEndOfDocument(nil)
        let end = try XCTUnwrap(view.caretPosition()).x
        view.moveLeftAndModifySelection(nil)
        view.moveLeftAndModifySelection(nil)
        XCTAssertEqual(try XCTUnwrap(view.caretPosition()).utf16Index, 3)
        view.deleteBackward(nil)
        XCTAssertEqual(view.string, "ABC")
        XCTAssertEqual(try XCTUnwrap(view.caretPosition()).utf16Index, 3)
        XCTAssertLessThan(try XCTUnwrap(view.caretPosition()).x, end)
    }
    @MainActor func testQueuedCaretReportCannotLeakFromPreviousBuffer() async {
        let (controller, window) = attached("First")
        defer { window.contentView = nil }
        let next = EditorBuffer(text: "Second")
        next.selection = NSRange(location: 2, length: 0)
        var reports: [CaretPosition] = []
        controller.onCaret = { reports.append($0) }
        controller.textView.moveToEndOfDocument(nil)
        controller.scheduleCaretReport()
        controller.synchronize(next)
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertFalse(reports.isEmpty)
        XCTAssertTrue(reports.allSatisfy { $0.utf16Index == 2 })
    }
    @MainActor func testIMECompositionSurvivesSwiftUIAndThemeUpdates() {
        let (controller, window) = attached()
        defer { window.contentView = nil }
        let view = controller.textView
        view.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(view.hasMarkedText())
        controller.synchronize(controller.buffer)
        controller.applyTheme(.classic, enabled: true)
        controller.applyTheme(.gothicRomance, enabled: true)
        XCTAssertTrue(view.hasMarkedText())
        view.insertText("日本", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertFalse(view.hasMarkedText())
        XCTAssertEqual(controller.buffer.text, "日本")
    }
    @MainActor func testRapidBufferSwitchesPreserveTextSelectionAndIsolateUndo() throws {
        let (controller, window) = attached("Первый")
        defer { window.contentView = nil }
        let first = controller.buffer
        let second = EditorBuffer(text: "Второй\nлист")
        controller.textView.moveToEndOfDocument(nil)
        edit(controller.textView, "!")
        for _ in 0..<20 {
            controller.synchronize(second)
            XCTAssertEqual(controller.textView.string, "Второй\nлист")
            controller.synchronize(first)
            XCTAssertEqual(controller.textView.string, "Первый!")
            XCTAssertEqual(controller.textView.selectedRange().location, 7)
        }
        XCTAssertFalse(controller.textView.undoManager?.canUndo ?? true)
        XCTAssertEqual(try XCTUnwrap(controller.textView.caretPosition()).utf16Index, 7)
    }
    @MainActor func testLongTextScrollAndResize() throws {
        let (controller, window) = attached(width: 400)
        defer { window.contentView = nil }
        edit(controller.textView, String(repeating: "Длинная строка English 🌹\n", count: 1000))
        XCTAssertGreaterThan(controller.buffer.text.count, 3000)
        XCTAssertGreaterThan(controller.scrollView.contentView.bounds.origin.y, 0)
        let end = try XCTUnwrap(controller.textView.caretPosition())
        controller.textView.moveToBeginningOfDocument(nil)
        controller.textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
        XCTAssertLessThan(try XCTUnwrap(controller.textView.caretPosition()).y, end.y)
        controller.textView.setFrameSize(NSSize(width: 220, height: controller.textView.frame.height))
        XCTAssertEqual(try XCTUnwrap(controller.textView.caretPosition()).utf16Index, 0)
    }
    @MainActor func testReflowRecomputesCaretWithoutChangingTextOrSelection() throws {
        let original = "A long English sentence with several words and русский текст."
        let (controller, window) = attached(original, width: 620)
        defer { window.contentView = nil }
        let view = controller.textView
        view.moveToEndOfDocument(nil)
        let before = try XCTUnwrap(view.caretPosition())
        view.setFrameSize(NSSize(width: 220, height: view.frame.height))
        let after = try XCTUnwrap(view.caretPosition())
        XCTAssertEqual(after.utf16Index, before.utf16Index)
        XCTAssertGreaterThan(after.y, before.y)
        XCTAssertLessThan(after.x, 220)
        XCTAssertEqual(controller.buffer.text, original)
    }
    @MainActor func testBufferSwitchDuringIMECommitsToOldBufferOnly() {
        let (controller, window) = attached()
        defer { window.contentView = nil }
        let original = controller.buffer
        controller.textView.setMarkedText("中文", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let next = EditorBuffer(text: "New sheet")
        controller.synchronize(next)
        XCTAssertEqual(original.text, "中文")
        XCTAssertEqual(next.text, "New sheet")
        XCTAssertFalse(controller.textView.hasMarkedText())
        XCTAssertEqual(controller.textView.string, "New sheet")
    }
    @MainActor func testStudioAndThemeUpdatesPreserveTextSelectionAndUndo() {
        let (controller, window) = attached()
        defer { window.contentView = nil }
        edit(controller.textView, "Письмо")
        let range = controller.textView.selectedRange()
        controller.applyTheme(.classic, enabled: false)
        XCTAssertFalse(controller.textView.isEditable)
        controller.synchronize(controller.buffer)
        controller.applyTheme(.gothicRomance, enabled: true)
        XCTAssertTrue(controller.textView.isEditable)
        XCTAssertEqual(controller.buffer.text, "Письмо")
        XCTAssertEqual(controller.textView.selectedRange(), range)
        XCTAssertTrue(controller.textView.undoManager?.canUndo == true)
    }
    @MainActor func testProportionalFontAndRailClamping() throws {
        let (controller, window) = attached("WiWi")
        defer { window.contentView = nil }
        let view = controller.textView
        view.font = .systemFont(ofSize: 18)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        let start = try XCTUnwrap(view.caretPosition()).x
        view.setSelectedRange(NSRange(location: 1, length: 0))
        let wide = try XCTUnwrap(view.caretPosition()).x - start
        view.setSelectedRange(NSRange(location: 2, length: 0))
        let narrow = try XCTUnwrap(view.caretPosition()).x - start - wide
        XCTAssertGreaterThan(wide, narrow)
        XCTAssertEqual(CarriageGeometry.position(caretX: -100, editorOriginX: 0, windowWidth: 680), 96)
        XCTAssertEqual(CarriageGeometry.position(caretX: 9000, editorOriginX: 200, windowWidth: 680), 584)
    }
}
