import XCTest
import SwiftUI
import AppKit
@testable import PlatenMac

@MainActor final class LocalizationTests: XCTestCase {
    private func directory() -> URL {
        var root = URL(fileURLWithPath:#filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("work/localization-tests/\(UUID().uuidString)")
    }
    private func editors(_ view: NSView) -> [WritingTextView] { (view as? WritingTextView).map { [$0] } ?? view.subviews.flatMap(editors) }
    private func headers(_ view: NSView) -> [StudioHeaderControl] { (view as? StudioHeaderControl).map { [$0] } ?? view.subviews.flatMap(headers) }
    func testTwoLanguagesPersistAndUnsupportedValuesFallBackSafely() throws {
        XCTAssertEqual(AppLanguage.allCases.map(\.rawValue),["ru","en"])
        let preferences = MemoryAppearancePreferences()
        let store = LanguageStore(preferences:preferences)
        XCTAssertEqual(store.language,.ru)
        store.language = .en
        XCTAssertEqual(LanguageStore(preferences:preferences).language,.en)
        preferences.set(Data(#""fr""#.utf8),forKey:LanguageStore.storageKey)
        XCTAssertEqual(LanguageStore(preferences:preferences).language,.ru)
        preferences.set(Data("damaged".utf8),forKey:LanguageStore.storageKey)
        XCTAssertEqual(LanguageStore(preferences:preferences).language,.ru)
    }
    func testCatalogLoadsAndCoversPrimaryInterfaceWithoutEmptyTranslations() {
        XCTAssertGreaterThan(Localizer.english.count,240)
        XCTAssertTrue(Localizer.english.values.allSatisfy { !$0.isEmpty })
        for key in ["Ящик","Сохранить","Скопировать текст","Поделиться","Бумага и чернила","Каретка","Оформление и свет","Звук и печать","Украшения","Атмосфера","Язык","Резервная копия","Корзина","Ночной свет","Начните здесь","Сохранено локально"] {
            XCTAssertNotEqual(Localizer.text(key,language:.en),key)
            XCTAssertEqual(Localizer.text(key,language:.ru),key)
        }
        XCTAssertEqual(Localizer.text("missing.key.safe",language:.en),"missing.key.safe")
    }
    func testInterpolationsPreserveNamesUnicodeAndLiteralTokens() {
        let name = "Ящик {0} Сохранить 👩🏽‍💻 е\u{301}"
        let message: VMessage = "Действия с письмом \(name)"
        XCTAssertEqual(Localizer.text(message,language:.en),"Letter actions: "+name)
        XCTAssertEqual(Localizer.text(message,language:.ru),"Действия с письмом "+name)
        XCTAssertEqual(Localizer.text("В корзину «\(name)»?",language:.en),"Move “\(name)” to Trash?")
        let count: VMessage = "\(42) процентов"
        XCTAssertEqual(Localizer.text(count,language:.en),"42 percent")
    }
    func testLanguageChangeUpdatesAllNativeHeadersWithoutResettingExpansion() async throws {
        _ = NSApplication.shared
        let store = LanguageStore(preferences:MemoryAppearancePreferences())
        let state = StudioDisclosureState(expanded:[.language,.carriage])
        let host = NSHostingView(rootView:StudioPanelView(appearance:ThemeStore(defaults:MemoryAppearancePreferences()),nightlight:.constant(false),showMachine:.constant(true),disclosures:state,close:{}).vesperaLocalized(store:store).frame(width:480,height:800))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:480,height:800),styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = host; defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded(); try await Task.sleep(for:.milliseconds(100))
        let before = headers(host)
        XCTAssertTrue(before.contains { $0.title.trimmingCharacters(in:.whitespaces) == "Язык" })
        store.language = .en
        try await Task.sleep(for:.milliseconds(100))
        let after = headers(host)
        XCTAssertEqual(before.count,after.count)
        for button in after { XCTAssertEqual(button.title.trimmingCharacters(in:.whitespaces),Localizer.text(button.section.title,language:.en)) }
        XCTAssertEqual(state.expanded,[.language,.carriage])
        XCTAssertEqual(before.map(ObjectIdentifier.init),after.map(ObjectIdentifier.init))
    }
    func testLanguageChangePreservesNativeEditorMarkedIMESelectionAndUndo() async throws {
        _ = NSApplication.shared
        let directory = directory(); defer { try? FileManager.default.removeItem(at:directory) }
        let library = LibrarySession(repository:LibraryRepository(directory:directory),debounceDelay:.seconds(60))
        library.draft.buffer.text = "Ящик Сохранить Чернила\nПривет Hello"
        XCTAssertTrue(library.renameDocument(try XCTUnwrap(library.activeDocumentID),to:"Язык"))
        let language = LanguageStore(preferences:MemoryAppearancePreferences()), launch = LaunchSession(); launch.finished = true
        let host = NSHostingView(rootView:RootView(library:library).environmentObject(launch).environmentObject(ThemeStore(defaults:MemoryAppearancePreferences())).environmentObject(library.draft).vesperaLocalized(store:language).frame(width:680,height:620))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:680,height:620),styleMask:[.titled],backing:.buffered,defer:false)
        window.contentView = host; defer { _ = library.draft.flush(); window.contentView = nil }
        host.layoutSubtreeIfNeeded(); try await Task.sleep(for:.milliseconds(150))
        let editor = try XCTUnwrap(editors(host).first)
        window.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location:(editor.string as NSString).length,length:0))
        editor.insertText("!",replacementRange:NSRange(location:NSNotFound,length:0)); editor.breakUndoCoalescing()
        XCTAssertTrue(editor.undoManager?.canUndo == true)
        editor.setMarkedText("にほん",selectedRange:NSRange(location:3,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
        XCTAssertTrue(editor.hasMarkedText())
        let text = editor.string, selection = editor.selectedRange(), modelText = library.draft.buffer.text
        let bytes = try Data(contentsOf:library.repository.fileURL)
        language.language = .en
        try await Task.sleep(for:.milliseconds(100))
        XCTAssertTrue(try XCTUnwrap(editors(host).first) === editor)
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertEqual(editor.string,text); XCTAssertEqual(editor.selectedRange(),selection)
        XCTAssertEqual(library.draft.buffer.text,modelText)
        XCTAssertTrue(editor.undoManager?.canUndo == true)
        XCTAssertEqual(try Data(contentsOf:library.repository.fileURL),bytes)
        XCTAssertEqual(library.archive?.activeDocument?.title,"Язык")
        editor.unmarkText()
    }
    func testLanguageBackupDoesNotChangeOtherPreferencesAndOldBackupsDefaultToRussian() throws {
        let preferences = MemoryAppearancePreferences()
        let appearance = ThemeStore(defaults:preferences); appearance.selectCarriage(.devil); appearance.setCarriageColor(.burgundy)
        let original = preferences.data(forKey:CarriagePreferences.storageKey)
        let language = LanguageStore(preferences:preferences); language.language = .en
        let settings = BackupSettings.capture(preferences); try settings.validate()
        language.language = .ru
        settings.apply(to:preferences); language.reload()
        XCTAssertEqual(language.language,.en)
        XCTAssertEqual(preferences.data(forKey:CarriagePreferences.storageKey),original)
        var legacy = settings; legacy.data.removeValue(forKey:LanguageStore.storageKey)
        try legacy.validate(); legacy.apply(to:preferences); language.reload()
        XCTAssertEqual(language.language,.ru)
    }
    func testEnglishAndRussianSearchFindLanguageAndExistingSections() {
        for query in ["language","English","Русский","язык"] { XCTAssertTrue(StudioSection.visible(query:query,hasSound:true,hasLibrary:true).contains(.language)) }
        XCTAssertTrue(StudioSection.visible(query:"brightness",hasSound:true,hasLibrary:true).contains(.appearance))
        XCTAssertTrue(StudioSection.visible(query:"cat",hasSound:true,hasLibrary:true).contains(.carriage))
        XCTAssertTrue(StudioSection.visible(query:"trash",hasSound:true,hasLibrary:true).isEmpty) // Trash remains in Library.
    }
    func testNativeExportMenusTranslateWithoutChangingActionsOrFormats() throws {
        var selected: [LetterExportFormat] = []
        let actions = LetterMenuActions(save:{selected.append($0)},copyText:{},share:{_,_ in})
        let menu = LetterActionMenu.make(actions:actions,language:.en)
        let rows = menu.items.dropFirst().filter { !$0.isSeparatorItem }
        XCTAssertEqual(rows.map(\.title),["Save","Copy text","Share"])
        let save = try XCTUnwrap(rows.first?.submenu)
        XCTAssertEqual(save.items.map(\.title),["PNG (.png)","PDF (.pdf)","Text (.txt)"])
        for item in save.items { XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action),to:item.target,from:item)) }
        XCTAssertEqual(selected,[.png,.pdf,.txt])
    }
    func testLanguagePickerActionUpdatesInterfacePreferenceAndSurvivesRecreation() async throws {
        _ = NSApplication.shared
        let preferences = MemoryAppearancePreferences()
        let store = LanguageStore(preferences:preferences)
        let host = NSHostingView(rootView:LanguageControls(store:store).vesperaLocalized(store:store).frame(width:380,height:100))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:380,height:100),styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = host; defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded(); try await Task.sleep(for:.milliseconds(50))
        func pickers(_ view: NSView) -> [NSPopUpButton] { (view as? NSPopUpButton).map { [$0] } ?? view.subviews.flatMap(pickers) }
        let picker = try XCTUnwrap(pickers(host).first)
        for option in [AppLanguage.en,.ru,.en] {
            picker.selectItem(at:try XCTUnwrap(AppLanguage.allCases.firstIndex(of:option)))
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(picker.action),to:picker.target,from:picker))
            try await Task.sleep(for:.milliseconds(30))
            XCTAssertEqual(store.language,option)
            XCTAssertEqual(picker.title,option.title)
            XCTAssertEqual(LanguageStore(preferences:preferences).language,option)
        }
    }

    func testEnglishAppearanceSearchKeepsInnerSettingsVisible() async throws {
        _ = NSApplication.shared
        let language = LanguageStore(preferences:MemoryAppearancePreferences()); language.language = .en
        for query in ["Appearance and light","brightness","beam width","nightlight","Amber","Янтарный"] {
            XCTAssertTrue(AppearanceControls.matches(query))
            let host = NSHostingView(rootView:AppearanceControls(store:ThemeStore(defaults:MemoryAppearancePreferences()),query:query,nightlight:.constant(false)).vesperaLocalized(store:language).frame(width:380))
            let window = NSWindow(contentRect:NSRect(x:0,y:0,width:380,height:700),styleMask:[.borderless],backing:.buffered,defer:false)
            window.contentView = host; defer { window.contentView = nil }
            host.layoutSubtreeIfNeeded(); try await Task.sleep(for:.milliseconds(30))
            XCTAssertGreaterThan(host.fittingSize.height,200,"Search found a heading but hid its controls: \(query)")
        }
    }

}
