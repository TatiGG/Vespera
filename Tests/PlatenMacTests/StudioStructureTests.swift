import XCTest
import SwiftUI
import AppKit
@testable import PlatenMac

@MainActor final class StudioStructureTests: XCTestCase {
    private func directory() throws -> URL {
        var root = URL(fileURLWithPath:#filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("work/studio-structure-tests/\(UUID().uuidString)")
    }
    private func headers(_ view: NSView) -> [StudioHeaderControl] {
        (view as? StudioHeaderControl).map { [$0] } ?? view.subviews.flatMap(headers)
    }
    func testOnlyWorkingSectionsAreAvailableAndRemovedEntriesAreNotSearchable() {
        XCTAssertEqual(StudioSection.visible(query:"",hasSound:true,hasLibrary:true).map(\.title),["Бумага и чернила","Каретка","Оформление и свет","Звук и печать","Украшения","Атмосфера","Язык","Резервная копия"])
        for removed in ["Недавно удалённые","ВАШИ ЗАМЕТКИ","Экран","Бумага и чернила по умолчанию","Марки и рамки","ВАШЕ ПРОСТРАНСТВО ДЛЯ ПИСЬМА","Машинка и рельс","Макет страницы и печать","Позже"] {
            XCTAssertTrue(StudioSection.visible(query:removed,hasSound:true,hasLibrary:true).isEmpty,removed)
        }
        XCTAssertFalse(StudioSection.visible(query:"",hasSound:false,hasLibrary:false).contains(.sound))
        XCTAssertFalse(StudioSection.visible(query:"",hasSound:false,hasLibrary:false).contains(.backup))
    }
    func testSearchRevealsExistingControlsWithoutReintroducingPlaceholders() {
        XCTAssertTrue(StudioSection.visible(query:"Кошечка",hasSound:true,hasLibrary:true).contains(.carriage))
        XCTAssertTrue(StudioSection.visible(query:"Дьяволица",hasSound:true,hasLibrary:true).contains(.carriage))
        XCTAssertTrue(StudioSection.visible(query:"рамка",hasSound:true,hasLibrary:true).contains(.paper))
        XCTAssertTrue(StudioSection.visible(query:"звонок",hasSound:true,hasLibrary:true).contains(.sound))
        XCTAssertEqual(StudioSection.visible(query:"   ",hasSound:true,hasLibrary:true),StudioSection.allCases)
    }
    func testExpansionStateIsIndependentAndSearchDoesNotCollapseOtherSections() {
        let state = StudioDisclosureState()
        for section in StudioSection.allCases {
            state.toggle(section); XCTAssertTrue(state.expanded.contains(section))
            state.toggle(section); XCTAssertFalse(state.expanded.contains(section))
        }
        state.toggle(.carriage); state.reveal([.sound,.decorations])
        XCTAssertEqual(state.expanded,[.carriage,.sound,.decorations])
        state.toggle(.sound); XCTAssertEqual(state.expanded,[.carriage,.decorations])
        state.reveal([.decorations]); XCTAssertEqual(state.expanded,[.carriage,.decorations])
    }
    func testAllHeadersAcceptArrowTitleAndTrailingAreaWithOneTogglePerAction() async throws {
        _ = NSApplication.shared
        let directory = try directory(); defer { try? FileManager.default.removeItem(at:directory) }
        let library = LibrarySession(repository:LibraryRepository(directory:directory))
        let sound = TypewriterSoundController(preferences:MemoryAppearancePreferences(),output:SilentTypewriterOutput())
        let state = StudioDisclosureState(), store = ThemeStore(defaults:MemoryAppearancePreferences())
        let host = NSHostingView(rootView:StudioPanelView(appearance:store,sound:sound,library:library,nightlight:.constant(false),showMachine:.constant(true),disclosures:state,close:{}).environment(\.platenTheme,Theme.gothicRomance).frame(width:480,height:800))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:480,height:800),styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = host; defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded(); try await Task.sleep(for:.milliseconds(100))
        let buttons = headers(host)
        XCTAssertEqual(buttons.map(\.section),StudioSection.allCases)
        for button in buttons {
            XCTAssertEqual(button.bounds.height,44,accuracy:0.1)
            XCTAssertGreaterThanOrEqual(button.bounds.width,380,"The header must span the full content row")
            for x in [CGFloat(8),button.bounds.width*0.5,button.bounds.width-8] {
                let local = NSPoint(x:x,y:button.bounds.midY)
                XCTAssertTrue(button.hitTest(button.convert(local,to:button.superview)) === button)
                button.performClick(nil)
                try await Task.sleep(for:.milliseconds(30))
                XCTAssertTrue(state.expanded.contains(button.section))
                XCTAssertTrue(button.expanded)
                button.performClick(nil)
                try await Task.sleep(for:.milliseconds(30))
                XCTAssertFalse(state.expanded.contains(button.section))
                XCTAssertFalse(button.expanded)
            }
        }
    }
    func testHeaderSpaceEnterAndAccessibilityActivationUseTheSameState() throws {
        _ = NSApplication.shared
        let state = StudioDisclosureState()
        let button = StudioHeaderControl(frame:NSRect(x:0,y:0,width:400,height:44))
        button.activate = { state.toggle(.decorations) }
        let window = NSWindow(contentRect:button.frame,styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = button; defer { window.contentView = nil }
        XCTAssertTrue(window.makeFirstResponder(button))
        for (index,code) in [UInt16(49),36].enumerated() {
            let event = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,characters:code == 49 ? " " : "\r",charactersIgnoringModifiers:"",isARepeat:false,keyCode:code))
            window.sendEvent(event)
            XCTAssertEqual(state.expanded.contains(.decorations),index == 0)
        }
        XCTAssertTrue(button.accessibilityPerformPress())
        XCTAssertTrue(state.expanded.contains(.decorations))
    }
    func testOpeningEverySectionDoesNotChangeDocumentOrSavedSettings() async throws {
        _ = NSApplication.shared
        let directory = try directory(); defer { try? FileManager.default.removeItem(at:directory) }
        let library = LibrarySession(repository:LibraryRepository(directory:directory))
        library.draft.buffer.text = "Прежний текст. Hello 🌹"
        XCTAssertTrue(library.setFavorite(try XCTUnwrap(library.activeDocumentID),enabled:true))
        let bytes = try Data(contentsOf:library.repository.fileURL)
        let preferences = MemoryAppearancePreferences()
        let actual = ThemeStore(defaults:preferences)
        actual.selectCarriage(.devil); actual.setCarriageColor(.burgundy)
        let settings = BackupSettings.capture(preferences)
        let sound = TypewriterSoundController(preferences:preferences,output:SilentTypewriterOutput())
        let state = StudioDisclosureState(expanded:Set(StudioSection.allCases))
        let host = NSHostingView(rootView:StudioPanelView(appearance:actual,sound:sound,library:library,nightlight:.constant(false),showMachine:.constant(true),disclosures:state,close:{}).environment(\.platenTheme,Theme.gothicRomance).frame(width:480,height:700))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:480,height:700),styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = host; defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded(); try await Task.sleep(for:.milliseconds(100))
        XCTAssertEqual(try Data(contentsOf:library.repository.fileURL),bytes)
        // Creating the sound controller reads preferences; displaying settings never writes them.
        XCTAssertEqual(BackupSettings.capture(preferences),settings)
        XCTAssertEqual(actual.carriage.selected,.devil)
        XCTAssertEqual(actual.editorLighting.color,.burgundy)
        XCTAssertEqual(library.draft.buffer.text,"Прежний текст. Hello 🌹")
    }
    func testStyledPickerShowsCurrentValueAndUpdatesTheExistingBinding() async throws {
        _ = NSApplication.shared
        var selected = InkColor.wine
        let host = NSHostingView(rootView:StudioPicker("Чернила",selection:Binding(get:{selected},set:{selected=$0}),options:InkColor.allCases,title:{$0.title}).environment(\.platenTheme,Theme.gothicRomance).frame(width:380,height:40))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:380,height:40),styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = host; defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded(); try await Task.sleep(for:.milliseconds(50))
        func pickers(_ view: NSView) -> [NSPopUpButton] { (view as? NSPopUpButton).map { [$0] } ?? view.subviews.flatMap(pickers) }
        let picker = try XCTUnwrap(pickers(host).first)
        XCTAssertEqual(picker.title,InkColor.wine.title)
        XCTAssertEqual(picker.selectedItem?.title,InkColor.wine.title)
        let index = try XCTUnwrap(InkColor.allCases.firstIndex(of:.gold))
        picker.selectItem(at:index)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(picker.action),to:picker.target,from:picker))
        XCTAssertEqual(selected,.gold)
        XCTAssertEqual(picker.title,InkColor.gold.title)
        XCTAssertFalse(picker.isBordered)
    }

}
