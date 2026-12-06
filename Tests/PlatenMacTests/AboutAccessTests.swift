import XCTest
import AppKit
import SwiftUI
@testable import PlatenMac

@MainActor final class AboutAccessTests: XCTestCase {
    func testNativeInfoActionAndKeyboardUseOneHandlerWithLocalizedLabels() throws {
        _ = NSApplication.shared
        let button = AboutInformationControl(frame:NSRect(x:0,y:0,width:44,height:34))
        var calls = 0; button.openAbout = { calls += 1 }
        for language in AppLanguage.allCases {
            button.configure(language:language,tint:.white)
            XCTAssertEqual(button.toolTip,Localizer.text("О Vespera",language:language))
            XCTAssertEqual(button.accessibilityLabel(),button.toolTip)
            XCTAssertNotNil(button.image)
            button.performClick(nil)
            XCTAssertTrue(button.accessibilityPerformPress())
            for code in [UInt16(49),36] {
                let event = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,characters:" ",charactersIgnoringModifiers:" ",isARepeat:false,keyCode:code))
                button.keyDown(with:event)
            }
        }
        XCTAssertEqual(calls,8)
        XCTAssertTrue(button.acceptsFirstResponder)
    }
    func testAboutControllerRetainsSameCustomWindowAfterClose() throws {
        _ = NSApplication.shared
        let controller = AboutVesperaWindow()
        let original = controller.prepareWindow()
        XCTAssertNotNil(original.contentView)
        XCTAssertEqual(original.contentMinSize,NSSize(width:460,height:420))
        original.close()
        XCTAssertTrue(controller.prepareWindow() === original)
        XCTAssertFalse(original.isReleasedWhenClosed)
    }
    private func find(_ view: NSView) -> AboutInformationControl? {
        if let button = view as? AboutInformationControl { return button }
        for child in view.subviews { if let button = find(child) { return button } }
        return nil
    }
    func testRealEditorContainsInfoControlAtBothWidthsAndPreservesBuffer() async throws {
        _ = NSApplication.shared
        for width in [680.0,1200.0] {
            let buffer = EditorBuffer(text:"Привет Hello")
            let host = NSHostingView(rootView:EditorView(appearance:ThemeStore(defaults:MemoryAppearancePreferences()),buffer:buffer).frame(width:width,height:620))
            host.frame = NSRect(x:0,y:0,width:width,height:620)
            let window = NSWindow(contentRect:host.frame,styleMask:[.borderless],backing:.buffered,defer:false)
            window.contentView = host; defer { window.contentView = nil }
            host.layoutSubtreeIfNeeded(); try await Task.sleep(for:.milliseconds(100))
            let button = try XCTUnwrap(find(host))
            let rect = button.convert(button.bounds,to:host)
            XCTAssertTrue(host.bounds.contains(rect))
            XCTAssertEqual(rect.width,44,accuracy:1)
            XCTAssertEqual(rect.height,34,accuracy:1)
            var presses = 0; button.openAbout = { presses += 1 }
            button.performClick(nil)
            XCTAssertEqual(presses,1); XCTAssertEqual(buffer.text,"Привет Hello")
        }
    }
    func testUnapprovedPublicURLsAreNotDisplayedAsFakeLinks() {
        XCTAssertNil(AppReleaseInfo.publicURL(key:"VesperaSupportURL"))
        XCTAssertNil(AppReleaseInfo.publicURL(key:"VesperaPrivacyPolicyURL"))
    }
}
