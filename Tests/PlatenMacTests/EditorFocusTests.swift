import XCTest
import SwiftUI
import AppKit
@testable import PlatenMac

final class EditorFocusTests: XCTestCase {
    @MainActor func testHostedEditorReceivesInitialFocusAndTyping() async throws {
        _ = NSApplication.shared
        let buffer = EditorBuffer()
        let host = NSHostingView(rootView: EditorView(appearance: ThemeStore(defaults: MemoryAppearancePreferences()), buffer: buffer).frame(width: 1280, height: 900))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 900), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        func find(_ view: NSView) -> WritingTextView? {
            if let text = view as? WritingTextView { return text }
            return view.subviews.lazy.compactMap(find).first
        }
        let text = try XCTUnwrap(find(host))
        XCTAssertTrue(text.isEditable)
        XCTAssertTrue(text.acceptsFirstResponder)
        XCTAssertTrue(window.firstResponder === text)
        if let responder = window.firstResponder as? NSTextInputClient {
            responder.insertText("Привет Hello", replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        XCTAssertEqual(buffer.text, "Привет Hello")
    }
    @MainActor func testStudioDoesNotStealSearchFocusAndReturnsFocusToWriting() async throws {
        _ = NSApplication.shared
        let state = FocusHarness()
        let buffer = EditorBuffer()
        let host = NSHostingView(rootView: HostedFocusFixture(state: state, buffer: buffer))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 620), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        func find(_ view: NSView) -> WritingTextView? {
            if let text = view as? WritingTextView { return text }
            return view.subviews.lazy.compactMap(find).first
        }
        let text = try XCTUnwrap(find(host))
        XCTAssertTrue(window.firstResponder === text)
        state.studio = true
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(text.isEditable)
        XCTAssertFalse(window.firstResponder === text)
        let searchResponder = window.firstResponder
        buffer.requestFocus()
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertTrue(window.firstResponder === searchResponder)
        state.studio = false
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(text.isEditable)
        XCTAssertTrue(window.firstResponder === text)
        (window.firstResponder as? NSTextInputClient)?.insertText("После Studio", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(buffer.text, "После Studio")
    }

}


private final class FocusHarness: ObservableObject {
    @Published var studio = false
    let appearance = ThemeStore(defaults: MemoryAppearancePreferences())
}
private struct HostedFocusFixture: View {
    @ObservedObject var state: FocusHarness
    let buffer: EditorBuffer
    var body: some View {
        EditorView(previewStudio: state.studio, appearance: state.appearance, buffer: buffer)
            .frame(width: 680, height: 620)
    }
}
