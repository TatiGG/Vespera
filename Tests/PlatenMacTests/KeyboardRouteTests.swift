import XCTest
import AppKit
import SwiftUI
@testable import PlatenMac

@MainActor final class KeyboardRouteTests: XCTestCase {
    // Synthetic keyDown delivered to NSWindow, not direct calls to insertText.
    // Does not prove physical keyboard delivery or system pasteboard access.
    func testWindowKeyboardRouteAcrossThemesFocusDocumentsAndPersistence() async throws {
        _ = NSApplication.shared
        var root = URL(fileURLWithPath:#filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        for theme in Theme.allCases {
            for focus in [false,true] {
                let directory = root.appendingPathComponent("work/window-keyboard-tests/\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at:directory) }
                let library = LibrarySession(repository:LibraryRepository(directory:directory))
                XCTAssertTrue(library.createDocument())
                let id = try XCTUnwrap(library.activeDocumentID)
                let store = ThemeStore(defaults:MemoryAppearancePreferences())
                store.theme = theme
                store.atmosphere.focusMode = focus
                let launch = LaunchSession(); launch.finished = true
                let host = NSHostingView(rootView:RootView(library:library).environmentObject(launch).environmentObject(store).environmentObject(library.draft).frame(width:680,height:620))
                let window = NSWindow(contentRect:NSRect(x:0,y:0,width:680,height:620),styleMask:[.titled],backing:.buffered,defer:false)
                window.contentView = host
                defer { window.contentView = nil }
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for:.milliseconds(150))
                let text = try XCTUnwrap(window.firstResponder as? WritingTextView)
                XCTAssertTrue(text.acceptsFirstResponder)
                XCTAssertTrue(text.isEditable)
                XCTAssertTrue(text.isSelectable)
                let point = text.convert(NSPoint(x:20,y:15),to:host.superview)
                let hit = host.hitTest(point)
                XCTAssertTrue(hit === text || hit?.isDescendant(of:text) == true, "Editor click is intercepted by \(String(describing:hit))")
                func key(_ chars: String, code: UInt16 = 0) throws {
                    let event = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,characters:chars,charactersIgnoringModifiers:chars,isARepeat:false,keyCode:code))
                    window.sendEvent(event)
                }
                let beginning = try XCTUnwrap(text.caretPosition())
                for char in "Привет Hello" { try key(String(char)); await Task.yield() }
                XCTAssertEqual(text.string,"Привет Hello")
                XCTAssertGreaterThan(try XCTUnwrap(text.caretPosition()).x,beginning.x)
                try key("\r",code:36)
                for char in "Next!" { try key(String(char)); await Task.yield() }
                try key("\u{7f}",code:51)
                let expected = "Привет Hello\nNext"
                XCTAssertEqual(text.string,expected)
                XCTAssertEqual(library.draft.buffer.text,expected)
                XCTAssertEqual(text.selectedRange().location,(expected as NSString).length)
                XCTAssertGreaterThan(try XCTUnwrap(text.caretPosition()).y,beginning.y)
                XCTAssertTrue(window.firstResponder === text,"Native view must remain first responder")
                text.breakUndoCoalescing()
                try key("?")
                text.breakUndoCoalescing()
                XCTAssertTrue(text.tryToPerform(#selector(WritingTextView.undo(_:)),with:nil))
                XCTAssertEqual(text.string,expected)
                XCTAssertTrue(text.tryToPerform(#selector(WritingTextView.redo(_:)),with:nil))
                XCTAssertEqual(text.string,expected+"?")
                XCTAssertTrue(text.tryToPerform(#selector(NSText.selectAll(_:)),with:nil))
                XCTAssertEqual(text.selectedRange().length,(text.string as NSString).length)
                text.setSelectedRange(NSRange(location:(text.string as NSString).length,length:0))
                XCTAssertTrue(library.draft.flush())
                XCTAssertTrue(library.createDocument())
                XCTAssertTrue(library.openDocument(id))
                try await Task.sleep(for:.milliseconds(80))
                XCTAssertTrue(window.firstResponder === text,"Switching documents must reuse the native editor")
                for char in " edit" { try key(String(char)); await Task.yield() }
                XCTAssertTrue(library.draft.flush())
                let restored = LibrarySession(repository:LibraryRepository(directory:directory))
                XCTAssertEqual(restored.activeDocumentID,id)
                XCTAssertEqual(restored.draft.buffer.text,expected+"? edit")
            }
        }
    }
}
