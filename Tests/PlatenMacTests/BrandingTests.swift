import XCTest
import AppKit
import SwiftUI
@testable import PlatenMac

@MainActor final class BrandingTests: XCTestCase {
    func testLaunchTextFitsAllRequestedWindowSizes() throws {
        for size in BrandingProof.sizes {
            let composition = LaunchComposition(size:size), bounds = CGRect(origin:.zero,size:size)
            for rect in [composition.title,composition.subtitle,composition.invitation,composition.skip] {
                XCTAssertTrue(bounds.contains(rect))
            }
            let titleFont = try XCTUnwrap(NSFont(name:"Georgia-Italic",size:composition.titleSize))
            let name = NSAttributedString(string:AppBrand.name,attributes:[.font:titleFont,.kern:1.5]).size()
            XCTAssertLessThan(name.width,composition.title.width)
            XCTAssertLessThan(name.height,composition.title.height)
            let subtitle = NSAttributedString(string:AppBrand.subtitle,attributes:[.font:NSFont.monospacedSystemFont(ofSize:11,weight:.regular),.kern:3.0]).size()
            XCTAssertLessThan(subtitle.width,composition.subtitle.width)
            XCTAssertFalse(composition.title.intersects(composition.subtitle))
            XCTAssertFalse(composition.subtitle.intersects(composition.invitation))
            XCTAssertLessThan(composition.invitation.maxY,composition.railY-60)
            XCTAssertGreaterThan(composition.skip.minY,composition.railY+42)
        }
    }
    func testSkipCompletesOnlyOnceAndDoesNotWaitForAnimation() async {
        let presentation = LaunchPresentation()
        var finished = 0
        presentation.finish { finished += 1 }
        presentation.finish { finished += 1 }
        await presentation.play(reduceMotion:false) { finished += 1 }
        XCTAssertEqual(finished,1)
        XCTAssertTrue(presentation.completed)
        XCTAssertFalse(presentation.light)
    }
    func testReduceMotionShowsAllElementsAndFinishesWithoutMovement() async {
        let presentation = LaunchPresentation()
        var finished = 0
        await presentation.play(reduceMotion:true) { finished += 1 }
        XCTAssertTrue(presentation.light)
        XCTAssertTrue(presentation.title)
        XCTAssertTrue(presentation.ornaments)
        XCTAssertEqual(finished,1)
        await presentation.play(reduceMotion:true) { finished += 1 }
        XCTAssertEqual(finished,1)
    }
    func testCancellingLaunchDoesNotTriggerEditorTransition() async {
        let presentation = LaunchPresentation()
        var finished = 0
        let task = Task { await presentation.play(reduceMotion:false) { finished += 1 } }
        task.cancel()
        await task.value
        XCTAssertEqual(finished,0)
        XCTAssertFalse(presentation.completed)
    }
    func testNewApplicationSessionShowsLaunchAgainButDocumentSwitchDoesNotResetIt() throws {
        let session = LaunchSession()
        XCTAssertFalse(session.finished)
        session.finished = true
        var root = URL(fileURLWithPath:#filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent("work/branding-tests/\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at:directory) }
        let library = LibrarySession(repository:LibraryRepository(directory:directory))
        let id = try XCTUnwrap(library.activeDocumentID)
        library.draft.buffer.text = "Прежнее письмо 🌹 Hello"
        XCTAssertTrue(library.createDocument())
        XCTAssertTrue(library.openDocument(id))
        XCTAssertTrue(session.finished)
        XCTAssertEqual(library.draft.buffer.text,"Прежнее письмо 🌹 Hello")
        XCTAssertFalse(LaunchSession().finished)
    }
    func testSplashDoesNotWriteLibraryOrPreferences() async throws {
        _ = NSApplication.shared
        var root = URL(fileURLWithPath:#filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent("work/branding-preserve/\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at:directory) }
        let library = LibrarySession(repository:LibraryRepository(directory:directory))
        library.draft.buffer.text = "Старое письмо не меняется"
        XCTAssertTrue(library.draft.flush())
        let bytes = try Data(contentsOf:library.repository.fileURL)
        let preferences = MemoryAppearancePreferences()
        let store = ThemeStore(defaults:preferences)
        store.theme = .classic
        let before = BackupSettings.capture(preferences)
        let launch = LaunchSession()
        let host = NSHostingView(rootView:RootView(library:library).environmentObject(launch).environmentObject(store).environmentObject(library.draft).frame(width:680,height:620))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:680,height:620),styleMask:[.titled],backing:.buffered,defer:false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(2700))
        XCTAssertTrue(launch.finished)
        XCTAssertEqual(try Data(contentsOf:library.repository.fileURL),bytes)
        XCTAssertEqual(BackupSettings.capture(preferences),before)
        XCTAssertEqual(store.theme,.classic)
        XCTAssertEqual(library.draft.buffer.text,"Старое письмо не меняется")
    }
    func testBrandingMenuChangesLabelsWithoutChangingActionsOrShortcuts() {
        _ = NSApplication.shared
        let menu = NSMenu(), application = NSMenu(title:"PlatenMac")
        let root = NSMenuItem(title:"PlatenMac",action:nil,keyEquivalent:"")
        root.submenu = application; menu.addItem(root)
        let hide = NSMenuItem(title:"Hide PlatenMac",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        let quit = NSMenuItem(title:"Quit PlatenMac",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let unrelated = NSMenuItem(title:"Services",action:nil,keyEquivalent:"")
        application.addItem(hide); application.addItem(quit); application.addItem(unrelated)
        let processName = ProcessInfo.processInfo.processName
        AppBrand.updateApplicationMenu(menu)
        XCTAssertEqual(root.title,"Vespera")
        XCTAssertEqual(application.title,"Vespera")
        XCTAssertEqual(hide.title,"Скрыть Vespera")
        XCTAssertEqual(quit.title,"Завершить Vespera")
        XCTAssertEqual(hide.action,#selector(NSApplication.hide(_:)))
        XCTAssertEqual(quit.action,#selector(NSApplication.terminate(_:)))
        XCTAssertEqual(hide.keyEquivalent,"h"); XCTAssertEqual(quit.keyEquivalent,"q")
        XCTAssertEqual(unrelated.title,"Services")
        XCTAssertEqual(ProcessInfo.processInfo.processName,processName)
    }

}
