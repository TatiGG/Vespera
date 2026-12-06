import XCTest
import AppKit
@testable import PlatenMac

@MainActor final class LibraryBackupTests: XCTestCase {
    private func directory() throws -> URL {
        var root = URL(fileURLWithPath:#filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("work/backup-tests/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true)
        return url
    }
    func testRoundTripIncludesUnicodeStylesFoldersFavoriteAndTrash() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let repo = LibraryRepository(directory:dir)
        var a = try repo.load()
        a = try repo.createFolder(named:"Папка")
        let parent = try XCTUnwrap(a.folders.first?.id)
        a = try repo.createFolder(named:"Вложенная",in:parent)
        a = try repo.createDocument(in:a.folders.last?.id)
        var draft = try XCTUnwrap(a.activeDocument?.draft)
        draft.text = "Привет Hello 👩🏽‍💻 е\u{301}\nВторая строка"
        draft.letterAppearance = LetterAppearance(paperStyle:.burgundy,inkColor:.gold,frameStyle:.roses)
        _ = try repo.saveDraft(draft)
        _ = try repo.setFavorite(draft.id,enabled:true)
        a = try repo.load()
        a = try repo.deleteDocument(confirmed:XCTUnwrap(a.activeDocument))
        let settings = BackupSettings.capture(MemoryAppearancePreferences())
        let backup = LibraryBackup(createdAt:Date(),library:a,settings:settings)
        let data = try backup.encoded(repository:repo)
        let restored = try LibraryBackup.decode(data,repository:repo)
        XCTAssertEqual(restored.library,a)
        XCTAssertEqual(restored.library.trashItems.first?.documents.first?.draft,draft)
        XCTAssertTrue(restored.library.trashItems.first?.documents.first?.isFavorite == true)
    }
    func testCorruptionAndUnknownVersionRejectedWithoutWriting() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let repo = LibraryRepository(directory:dir)
        let a = try repo.load(), original = try Data(contentsOf:repo.fileURL)
        let data = try LibraryBackup(createdAt:Date(),library:a,settings:.capture(MemoryAppearancePreferences())).encoded(repository:repo)
        var envelope = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
        envelope["sha256"] = String(repeating:"0",count:64)
        XCTAssertThrowsError(try LibraryBackup.decode(JSONSerialization.data(withJSONObject:envelope),repository:repo))
        envelope["version"] = 99
        XCTAssertThrowsError(try LibraryBackup.decode(JSONSerialization.data(withJSONObject:envelope),repository:repo))
        XCTAssertThrowsError(try LibraryBackup.decode(Data("bad".utf8),repository:repo))
        XCTAssertEqual(try Data(contentsOf:repo.fileURL),original)
    }
    func testInvalidArchiveAndSettingsCannotBeBackedUp() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let repo = LibraryRepository(directory:dir)
        var a = try repo.load()
        a.activeDocumentID = UUID()
        XCTAssertThrowsError(try LibraryBackup(createdAt:Date(),library:a,settings:.capture(MemoryAppearancePreferences())).encoded(repository:repo))
        var settings = BackupSettings.capture(MemoryAppearancePreferences())
        settings.data["unrelated-setting"] = Data()
        XCTAssertThrowsError(try settings.validate())
        settings = .capture(MemoryAppearancePreferences())
        settings.data[ThemeStore.storageKey] = Data("{}".utf8)
        XCTAssertThrowsError(try settings.validate())
    }
    func testSettingsCaptureRestoreAndReloadWithoutTouchingOtherPreferences() throws {
        let prefs = MemoryAppearancePreferences()
        let theme = ThemeStore(defaults:prefs)
        theme.theme = .classic
        theme.lighting.brightness = 0.33
        theme.atmosphere.focusMode = true
        prefs.set(false,forKey:"nightlight")
        prefs.set(Data("keep".utf8),forKey:"unrelated")
        prefs.set(try JSONEncoder().encode(LibrarySortOrder.alphabetical),forKey:LibrarySearchController.storageKey)
        var audio = TypewriterSoundSettings(); audio.masterVolume = 0.41
        prefs.set(try JSONEncoder().encode(audio),forKey:TypewriterSoundController.storageKey)
        let saved = BackupSettings.capture(prefs)
        try saved.validate()
        theme.theme = .gothicRomance
        prefs.set(true,forKey:"nightlight")
        saved.apply(to:prefs); theme.reloadPreferences()
        XCTAssertEqual(theme.theme,.classic)
        XCTAssertEqual(theme.lighting.brightness,0.33,accuracy:0.001)
        XCTAssertTrue(theme.atmosphere.focusMode)
        XCTAssertEqual(prefs.object(forKey:"nightlight") as? Bool,false)
        XCTAssertEqual(prefs.data(forKey:"unrelated"),Data("keep".utf8))
        XCTAssertEqual(LibrarySearchController(preferences:prefs).sort,.alphabetical)
        XCTAssertEqual(try JSONDecoder().decode(TypewriterSoundSettings.self,from:XCTUnwrap(prefs.data(forKey:TypewriterSoundController.storageKey))).masterVolume,0.41,accuracy:0.001)
    }
    func testRestoreSameDocumentIDReplacesTextAndFutureAutosavesUseRestoredRecord() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let library = LibrarySession(repository:LibraryRepository(directory:dir))
        let original = try XCTUnwrap(library.archive)
        library.draft.buffer.text = "До восстановления"
        XCTAssertTrue(library.refresh())
        let revision = try XCTUnwrap(library.archive?.revision)
        let before = library.restorationID
        let recovery = try LibraryBackup(createdAt:Date(),library:XCTUnwrap(library.archive),settings:.capture(MemoryAppearancePreferences())).encoded(repository:library.repository)
        let recoveryURL = try library.restoreBackup(original,expectedRevision:revision,recovery:recovery)
        XCTAssertNotEqual(library.restorationID,before)
        XCTAssertEqual(library.draft.buffer.text,original.activeDocument?.draft.text)
        XCTAssertEqual(try LibraryBackup.read(recoveryURL,repository:library.repository).library.activeDocument?.draft.text,"До восстановления")
        library.draft.buffer.text = "После восстановления"
        XCTAssertTrue(library.draft.flush())
        let restarted = LibrarySession(repository:LibraryRepository(directory:dir))
        XCTAssertEqual(restarted.draft.buffer.text,"После восстановления")
        XCTAssertEqual(restarted.activeDocumentID,original.activeDocumentID)
    }
    func testStaleConfirmationAndInvalidReplacementLeaveBytesUnchanged() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let repo = LibraryRepository(directory:dir)
        let a = try repo.load()
        _ = try repo.createDocument(in:nil)
        let bytes = try Data(contentsOf:repo.fileURL)
        XCTAssertThrowsError(try repo.replaceFromBackup(a,expectedRevision:a.revision,recovery:Data()))
        XCTAssertEqual(try Data(contentsOf:repo.fileURL),bytes)
        var invalid = a; invalid.documents = []
        XCTAssertThrowsError(try repo.replaceFromBackup(invalid,expectedRevision:repo.load().revision,recovery:Data()))
        XCTAssertEqual(try Data(contentsOf:repo.fileURL),bytes)
    }
    func testAtomicReplacementFailurePreservesLibraryAndRecovery() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let good = LibraryRepository(directory:dir)
        let a = try good.load(), bytes = try Data(contentsOf:good.fileURL)
        let broken = LibraryRepository(directory:dir,write:{_,_ in throw CocoaError(.fileWriteOutOfSpace)})
        let recovery = try LibraryBackup(createdAt:Date(),library:a,settings:.capture(MemoryAppearancePreferences())).encoded(repository:good)
        XCTAssertThrowsError(try broken.replaceFromBackup(a,expectedRevision:a.revision,recovery:recovery))
        XCTAssertEqual(try Data(contentsOf:good.fileURL),bytes)
        let copy = try XCTUnwrap(FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil).first { $0.pathExtension == "platenbackup" })
        XCTAssertEqual(try LibraryBackup.read(copy,repository:good).library,a)
    }
    func testInternalDestinationProtectedIncludingSymlink() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let repo = LibraryRepository(directory:dir)
        _ = try repo.load()
        XCTAssertThrowsError(try LibraryBackup.checkDestination(repo.fileURL,repository:repo))
        let link = dir.deletingLastPathComponent().appendingPathComponent("link-\(UUID().uuidString)")
        try FileManager.default.createSymbolicLink(at:link,withDestinationURL:dir)
        defer { try? FileManager.default.removeItem(at:link) }
        XCTAssertThrowsError(try LibraryBackup.checkDestination(link.appendingPathComponent("copy"),repository:repo))
        XCTAssertNoThrow(try LibraryBackup.checkDestination(dir.deletingLastPathComponent().appendingPathComponent("backup.platenbackup"),repository:repo))
    }
    func testRestoreFlushFailureDoesNotApplySettingsOrReplaceLibrary() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let good = LibraryRepository(directory:dir)
        let a = try good.load(), original = try Data(contentsOf:good.fileURL)
        let broken = LibraryRepository(directory:dir,write:{_,_ in throw CocoaError(.fileWriteOutOfSpace)})
        let library = LibrarySession(repository:broken)
        let prefs = MemoryAppearancePreferences()
        let appearance = ThemeStore(defaults:prefs)
        appearance.theme = .classic
        let initial = BackupSettings.capture(prefs)
        let controller = LibraryBackupController(preferences:prefs)
        controller.pending = .init(backup:LibraryBackup(createdAt:Date(),library:a,settings:.capture(MemoryAppearancePreferences())),revision:a.revision)
        library.draft.buffer.text = "Несохранённые изменения"
        controller.confirm(library,appearance:appearance,sound:nil)
        XCTAssertNotNil(controller.message)
        XCTAssertNil(controller.pending)
        XCTAssertEqual(BackupSettings.capture(prefs),initial)
        XCTAssertEqual(try Data(contentsOf:good.fileURL),original)
        XCTAssertEqual(library.draft.buffer.text,"Несохранённые изменения")
    }
    func testDelayedAutosaveCallbacksCannotReplaceRestoredArchive() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let library = LibrarySession(repository:LibraryRepository(directory:dir))
        let a = try XCTUnwrap(library.archive)
        library.draft.buffer.text = "Старая очередь"
        library.draft.saveNow()
        XCTAssertTrue(library.refresh())
        let revision = try XCTUnwrap(library.archive?.revision)
        let recovery = try LibraryBackup(createdAt:Date(),library:XCTUnwrap(library.archive),settings:.capture(MemoryAppearancePreferences())).encoded(repository:library.repository)
        _ = try library.restoreBackup(a,expectedRevision:revision,recovery:recovery)
        try await Task.sleep(for:.milliseconds(50))
        XCTAssertEqual(library.archive?.activeDocument?.draft.text,a.activeDocument?.draft.text)
        XCTAssertEqual(library.draft.buffer.text,a.activeDocument?.draft.text)
        XCTAssertEqual(try library.repository.load().activeDocument?.draft.text,a.activeDocument?.draft.text)
        XCTAssertGreaterThan(try XCTUnwrap(library.archive?.revision),revision)
    }

    func testVersionOneBackupDoesNotMigrateOrModifySource() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let repo = LibraryRepository(directory:dir)
        let original = try repo.load(), bytes = try Data(contentsOf:repo.fileURL)
        XCTAssertEqual(original.version,1)
        let backup = LibraryBackup(createdAt:Date(),library:original,settings:.capture(MemoryAppearancePreferences()))
        let decoded = try LibraryBackup.decode(backup.encoded(repository:repo),repository:repo)
        XCTAssertEqual(decoded.library,original)
        XCTAssertEqual(decoded.library.version,1)
        XCTAssertEqual(try Data(contentsOf:repo.fileURL),bytes)
    }

    func testNativeEditorCannotFlushOrUndoPreRestoreTextWithSameDocumentID() throws {
        _ = NSApplication.shared
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let library = LibrarySession(repository:LibraryRepository(directory:dir))
        let original = try XCTUnwrap(library.archive)
        let controller = WritingEditorController(buffer:library.draft.buffer)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:500,height:90),styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = controller.scrollView
        defer { window.contentView = nil }
        window.makeFirstResponder(controller.textView)
        controller.textView.insertText("Текст до замены",replacementRange:NSRange(location:NSNotFound,length:0))
        controller.textView.breakUndoCoalescing()
        XCTAssertEqual(library.draft.buffer.text,"Текст до замены")
        XCTAssertTrue(library.refresh())
        let current = try XCTUnwrap(library.archive)
        let recovery = try LibraryBackup(createdAt:Date(),library:current,settings:.capture(MemoryAppearancePreferences())).encoded(repository:library.repository)
        _ = try library.restoreBackup(original,expectedRevision:current.revision,recovery:recovery)
        XCTAssertTrue(library.draft.flush()) // Native editor still contains old text until its next update.
        controller.textDidChange(Notification(name:NSText.didChangeNotification))
        XCTAssertEqual(library.draft.buffer.text,original.activeDocument?.draft.text)
        XCTAssertEqual(try library.repository.load().activeDocument?.draft.text,original.activeDocument?.draft.text)
        controller.synchronize(library.draft.buffer)
        XCTAssertEqual(controller.textView.string,original.activeDocument?.draft.text)
        XCTAssertFalse(controller.textView.undoManager?.canUndo ?? false)
        controller.textView.insertText("Новое",replacementRange:NSRange(location:NSNotFound,length:0))
        XCTAssertEqual(library.draft.buffer.text,"Новое")
    }

}
