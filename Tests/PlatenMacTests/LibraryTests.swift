import XCTest
import AppKit
import SwiftUI
@testable import PlatenMac

final class LibraryTests: XCTestCase {
    private func directory() throws -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent("work/stage-C-tests/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
    func testLegacyMigrationPreservesUnicodeIdentityDatesSelectionAndSource() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let legacy = AtomicDraftStore(directory: dir)
        let record = DraftRecord(id: UUID(), createdAt: Date(timeIntervalSince1970: 100), modifiedAt: Date(timeIntervalSince1970: 200), text: "Старое письмо 🌹\nEnglish 👩🏽‍💻", selectionLocation: 7, selectionLength: 2)
        try legacy.save(record)
        let bytes = try Data(contentsOf: legacy.fileURL)
        let repository = LibraryRepository(directory: dir)
        let archive = try repository.load()
        XCTAssertEqual(archive.documents.count, 1)
        XCTAssertEqual(archive.activeDocument?.draft, record)
        XCTAssertEqual(archive.activeDocumentID, record.id)
        XCTAssertEqual(try Data(contentsOf: legacy.fileURL), bytes)
        XCTAssertEqual(try repository.load(), archive)
    }
    func testCorruptLibraryNeverFallsBackToOldDraftOrOverwritesItself() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let legacy = AtomicDraftStore(directory: dir)
        try legacy.save(DraftRecord(id: UUID(), createdAt: Date(), modifiedAt: Date(), text: "Older text", selectionLocation: 0, selectionLength: 0))
        let repo = LibraryRepository(directory: dir)
        let corrupt = Data("{bad library}".utf8)
        try corrupt.write(to: repo.fileURL)
        XCTAssertThrowsError(try repo.load())
        XCTAssertEqual(try Data(contentsOf: repo.fileURL), corrupt)
        XCTAssertEqual(try legacy.load()?.text, "Older text")
    }
    func testCreateRenameMoveRoundTripAndCounts() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let repo = LibraryRepository(directory: dir)
        var archive = try repo.createFolder(named: "Письма")
        let folder = try XCTUnwrap(archive.folders.first)
        archive = try repo.createDocument(in: folder.id)
        let id = archive.activeDocumentID
        var record = try XCTUnwrap(archive.activeDocument?.draft)
        record.text = "👩🏽‍💻 е\u{301} English Русский\n"
        record.selectionLocation = (record.text as NSString).length
        archive = try repo.saveDraft(record)
        archive = try repo.renameDocument(id, to: "Любовное письмо")
        archive = try repo.renameFolder(folder.id, to: "Архив")
        archive = try repo.moveDocument(id, to: nil)
        XCTAssertEqual(archive.activeDocument?.title, "Любовное письмо")
        XCTAssertEqual(archive.activeDocument?.characterCount, record.text.count)
        XCTAssertEqual(archive.activeDocument?.draft.modifiedAt, record.modifiedAt)
        XCTAssertNil(archive.activeDocument?.folderID)
        archive = try repo.moveDocument(id, to: folder.id)
        XCTAssertEqual(archive.activeDocument?.folderID, folder.id)
        XCTAssertEqual(try LibraryRepository(directory: dir).load(), archive)
        XCTAssertEqual(archive.folders.first?.name, "Архив")
    }
    func testInvalidNamesDuplicateFoldersAndMissingDestinationDoNotWrite() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let repo = LibraryRepository(directory: dir)
        let archive = try repo.createFolder(named: "Архив")
        let original = try Data(contentsOf: repo.fileURL)
        XCTAssertThrowsError(try repo.createFolder(named: "архив"))
        XCTAssertThrowsError(try repo.createFolder(named: " \n "))
        XCTAssertThrowsError(try repo.renameDocument(archive.activeDocumentID, to: String(repeating: "x", count: 121)))
        XCTAssertThrowsError(try repo.moveDocument(archive.activeDocumentID, to: UUID()))
        XCTAssertEqual(try Data(contentsOf: repo.fileURL), original)
    }
    @MainActor func testCreationAndFastSwitchingFlushUnsavedTextAndRestoreSelections() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let library = LibrarySession(repository: LibraryRepository(directory: dir), debounceDelay: .seconds(3600))
        let first = try XCTUnwrap(library.activeDocumentID)
        library.draft.buffer.text = "Первый 🌹"
        library.draft.buffer.selection = NSRange(location: 3, length: 0)
        XCTAssertTrue(library.createDocument())
        let second = try XCTUnwrap(library.activeDocumentID)
        XCTAssertNotEqual(first, second)
        library.draft.buffer.text = "Second 🌙"
        library.draft.buffer.selection = NSRange(location: 5, length: 0)
        for _ in 0..<20 {
            XCTAssertTrue(library.openDocument(first))
            XCTAssertEqual(library.draft.buffer.text, "Первый 🌹")
            XCTAssertEqual(library.draft.buffer.selection.location, 3)
            XCTAssertTrue(library.openDocument(second))
            XCTAssertEqual(library.draft.buffer.text, "Second 🌙")
            XCTAssertEqual(library.draft.buffer.selection.location, 5)
        }
        let restored = LibrarySession(repository: LibraryRepository(directory: dir))
        XCTAssertEqual(restored.activeDocumentID, second)
        XCTAssertEqual(restored.draft.buffer.text, "Second 🌙")
    }
    @MainActor func testDeletionRequiresOneShotConfirmationAndCancelDoesNothing() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let library = LibrarySession(repository: LibraryRepository(directory: dir))
        let id = try XCTUnwrap(library.activeDocumentID)
        let before = try Data(contentsOf: library.repository.fileURL)
        XCTAssertFalse(library.confirmDeletion(UUID()))
        let request = try XCTUnwrap(library.requestDocumentDeletion(id))
        library.cancelDeletion()
        XCTAssertFalse(library.confirmDeletion(request.id))
        XCTAssertEqual(try Data(contentsOf: library.repository.fileURL), before)
        let confirmed = try XCTUnwrap(library.requestDocumentDeletion(id))
        XCTAssertTrue(library.confirmDeletion(confirmed.id))
        XCTAssertFalse(library.documents.contains { $0.id == id })
        XCTAssertEqual(library.documents.count, 1) // A fresh empty sheet replaces the last deleted letter.
        XCTAssertNotEqual(library.activeDocumentID, id)
        XCTAssertFalse(library.confirmDeletion(confirmed.id))
        let restored = LibrarySession(repository: LibraryRepository(directory: dir))
        XCTAssertFalse(restored.documents.contains { $0.id == id })
    }
    @MainActor func testChangedTextInvalidatesDeleteConfirmation() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let library = LibrarySession(repository: LibraryRepository(directory: dir), debounceDelay: .seconds(3600))
        let id = try XCTUnwrap(library.activeDocumentID)
        let request = try XCTUnwrap(library.requestDocumentDeletion(id))
        library.draft.buffer.text = "Changed after confirmation opened"
        XCTAssertFalse(library.confirmDeletion(request.id))
        XCTAssertTrue(library.documents.contains { $0.id == id })
        XCTAssertEqual(try library.repository.load().activeDocument?.draft.text, library.draft.buffer.text)
    }
    @MainActor func testFolderTrashRequiresConfirmationAndCanBeCancelled() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let library = LibrarySession(repository: LibraryRepository(directory: dir))
        XCTAssertTrue(library.createFolder(named: "Letters"))
        let folder = try XCTUnwrap(library.folders.first)
        let id = try XCTUnwrap(library.activeDocumentID)
        XCTAssertTrue(library.moveDocument(id, to: folder.id))
        XCTAssertNotNil(library.requestFolderDeletion(folder.id))
        library.cancelDeletion()
        XCTAssertTrue(library.moveDocument(id, to: nil))
        let request = try XCTUnwrap(library.requestFolderDeletion(folder.id))
        XCTAssertTrue(library.confirmDeletion(request.id))
        XCTAssertTrue(library.folders.isEmpty)
        XCTAssertEqual(library.documents.count, 1)
    }
    func testMetadataIsNotOverwrittenByAutosaveOfSameDocument() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let repo = LibraryRepository(directory: dir)
        var archive = try repo.load()
        var record = try XCTUnwrap(archive.activeDocument?.draft)
        archive = try repo.createFolder(named: "Folder")
        let folder = try XCTUnwrap(archive.folders.first)
        _ = try repo.renameDocument(record.id, to: "Renamed")
        _ = try repo.moveDocument(record.id, to: folder.id)
        record.text = "Autosaved Unicode 🌹"
        let updated = try repo.saveDraft(record)
        XCTAssertEqual(updated.activeDocument?.title, "Renamed")
        XCTAssertEqual(updated.activeDocument?.folderID, folder.id)
        XCTAssertEqual(updated.activeDocument?.draft.text, record.text)
    }
    @MainActor func testQueuedAutosaveCallbackCannotRevertRename() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let library = LibrarySession(repository: LibraryRepository(directory: dir), debounceDelay: .seconds(3600))
        let id = try XCTUnwrap(library.activeDocumentID)
        library.draft.buffer.text = "New text"
        library.draft.saveNow()
        XCTAssertTrue(library.renameDocument(id, to: "Latest title"))
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(library.archive?.activeDocument?.title, "Latest title")
        XCTAssertEqual(library.archive?.activeDocument?.draft.text, "New text")
    }
    @MainActor func testFailureBlocksSwitchAndPreservesLibraryAndMemory() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let good = LibraryRepository(directory: dir)
        let initial = try good.load()
        _ = try good.createDocument(in: nil)
        let before = try Data(contentsOf: good.fileURL)
        let failing = LibraryRepository(directory: dir) { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        let library = LibrarySession(repository: failing, debounceDelay: .seconds(3600))
        let active = library.activeDocumentID
        library.draft.buffer.text = "Must stay in memory"
        XCTAssertFalse(library.openDocument(initial.activeDocumentID))
        XCTAssertEqual(library.activeDocumentID, active)
        XCTAssertEqual(library.draft.buffer.text, "Must stay in memory")
        XCTAssertNotNil(library.errorMessage)
        XCTAssertEqual(try Data(contentsOf: good.fileURL), before)
    }
    @MainActor func testSwitchBeforeNativeUpdateCannotCommitOldTextIntoNewLetter() throws {
        _ = NSApplication.shared
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let library = LibrarySession(repository: LibraryRepository(directory: dir), debounceDelay: .seconds(3600))
        let controller = WritingEditorController(buffer: library.draft.buffer)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 50), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = controller.scrollView
        defer { window.contentView = nil }
        window.makeFirstResponder(controller.textView)
        controller.textView.insertText("First native letter", replacementRange: NSRange(location: NSNotFound, length: 0))
        let first = try XCTUnwrap(library.activeDocumentID)
        XCTAssertTrue(library.createDocument())
        let second = try XCTUnwrap(library.activeDocumentID)
        XCTAssertEqual(controller.textView.string, "First native letter") // SwiftUI has not synchronized yet.
        XCTAssertTrue(library.draft.flush())
        XCTAssertEqual(try library.repository.load().activeDocument?.draft.text, "")
        controller.synchronize(library.draft.buffer)
        XCTAssertEqual(controller.textView.string, "")
        controller.textView.insertText("Second native letter", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(library.openDocument(first))
        controller.synchronize(library.draft.buffer)
        XCTAssertEqual(controller.textView.string, "First native letter")
        XCTAssertTrue(library.openDocument(second))
        controller.synchronize(library.draft.buffer)
        XCTAssertEqual(controller.textView.string, "Second native letter")
    }
    @MainActor func testIdenticalTextDocumentsStillResetSelectionUndoAndCaret() throws {
        _ = NSApplication.shared
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let library = LibrarySession(repository: LibraryRepository(directory: dir), debounceDelay: .seconds(3600))
        library.draft.buffer.text = "Same text"
        library.draft.buffer.selection = NSRange(location: 1, length: 0)
        let first = try XCTUnwrap(library.activeDocumentID)
        XCTAssertTrue(library.createDocument())
        library.draft.buffer.text = "Same text"
        library.draft.buffer.selection = NSRange(location: 7, length: 0)
        XCTAssertTrue(library.draft.flush())
        let controller = WritingEditorController(buffer: library.draft.buffer)
        XCTAssertTrue(library.openDocument(first))
        controller.synchronize(library.draft.buffer)
        XCTAssertEqual(controller.textView.selectedRange().location, 1)
        XCTAssertFalse(controller.textView.undoManager?.canUndo ?? true)
    }
    func testFailedMigrationLeavesLegacyAndNoPartialLibrary() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let legacy = AtomicDraftStore(directory: dir)
        let record = DraftRecord(id: UUID(), createdAt: Date(), modifiedAt: Date(), text: "Keep this letter", selectionLocation: 4, selectionLength: 0)
        try legacy.save(record)
        let failed = LibraryRepository(directory: dir) { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        XCTAssertThrowsError(try failed.load())
        XCTAssertFalse(FileManager.default.fileExists(atPath: try failed.fileURL.path))
        XCTAssertEqual(try legacy.load(), record)
        XCTAssertEqual(try LibraryRepository(directory: dir).load().activeDocument?.draft, record)
    }
    @MainActor func testDeletedMigratedLetterDoesNotReappearFromLegacyFile() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let record = DraftRecord(id: UUID(), createdAt: Date(), modifiedAt: Date(), text: "Migrated", selectionLocation: 0, selectionLength: 0)
        try AtomicDraftStore(directory: dir).save(record)
        let library = LibrarySession(repository: LibraryRepository(directory: dir))
        let request = try XCTUnwrap(library.requestDocumentDeletion(record.id))
        XCTAssertTrue(library.confirmDeletion(request.id))
        let reopened = LibrarySession(repository: LibraryRepository(directory: dir))
        XCTAssertFalse(reopened.documents.contains { $0.id == record.id })
        XCTAssertEqual(reopened.draft.buffer.text, "")
        XCTAssertEqual(try AtomicDraftStore(directory: dir).load(), record)
    }
    @MainActor func testFailedDeleteLeavesRecordAndConsumesConfirmation() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let good = LibraryRepository(directory: dir)
        let archive = try good.load()
        let before = try Data(contentsOf: good.fileURL)
        let failed = LibraryRepository(directory: dir) { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        let library = LibrarySession(repository: failed)
        let request = try XCTUnwrap(library.requestDocumentDeletion(archive.activeDocumentID))
        XCTAssertFalse(library.confirmDeletion(request.id))
        XCTAssertNil(library.pendingDeletion)
        XCTAssertNotNil(library.errorMessage)
        XCTAssertEqual(try Data(contentsOf: good.fileURL), before)
        XCTAssertEqual(library.activeDocumentID, archive.activeDocumentID)
    }
    @MainActor func testFolderCannotBeDeletedIfItGainsLettersAfterPrompt() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let library = LibrarySession(repository: LibraryRepository(directory: dir))
        XCTAssertTrue(library.createFolder(named: "Folder"))
        let folder = try XCTUnwrap(library.folders.first)
        let request = try XCTUnwrap(library.requestFolderDeletion(folder.id))
        XCTAssertTrue(library.moveDocument(try XCTUnwrap(library.activeDocumentID), to: folder.id))
        XCTAssertFalse(library.confirmDeletion(request.id))
        XCTAssertEqual(library.folders.count, 1)
        XCTAssertEqual(library.documents.first?.folderID, folder.id)
    }
    func testUnsupportedAndBrokenReferencesAreReadOnly() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let repo = LibraryRepository(directory: dir)
        let valid = try repo.load()
        var dangling = valid
        dangling.documents[0].folderID = UUID()
        var duplicates = valid
        duplicates.documents.append(duplicates.documents[0])
        let fixtures = [Data("{\"version\":999}".utf8), try JSONEncoder().encode(dangling), try JSONEncoder().encode(duplicates)]
        for data in fixtures {
            try data.write(to: repo.fileURL, options: .atomic)
            XCTAssertThrowsError(try repo.load())
            XCTAssertEqual(try Data(contentsOf: repo.fileURL), data)
        }
    }
    @MainActor func testHostedLibraryEditorStillReceivesInputAndSwitchesSafely() async throws {
        _ = NSApplication.shared
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let library = LibrarySession(repository: LibraryRepository(directory: dir), debounceDelay: .seconds(3600))
        let launch = LaunchSession(); launch.finished = true
        let host = NSHostingView(rootView: RootView(library: library).environmentObject(launch).environmentObject(ThemeStore(defaults: MemoryAppearancePreferences())).environmentObject(library.draft).frame(width: 680, height: 620))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        let view = try XCTUnwrap(window.firstResponder as? WritingTextView)
        view.insertText("Hosted first", replacementRange: NSRange(location: NSNotFound, length: 0))
        let first = try XCTUnwrap(library.activeDocumentID)
        XCTAssertTrue(library.createDocument())
        let guardDelegate = try XCTUnwrap(window.delegate as? DraftWindowDelegate)
        XCTAssertTrue(guardDelegate.windowShouldClose(window))
        XCTAssertEqual(try library.repository.load().activeDocument?.draft.text, "")
        try await Task.sleep(for: .milliseconds(100))
        let secondView = try XCTUnwrap(window.firstResponder as? WritingTextView)
        secondView.insertText("Hosted second", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(library.openDocument(first))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual((window.firstResponder as? WritingTextView)?.string, "Hosted first")
        XCTAssertEqual(library.draft.buffer.text, "Hosted first")
    }
    @MainActor func testLibraryPanelSearchAndReturnToNativeEditor() async throws {
        _ = NSApplication.shared
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let library = LibrarySession(repository: LibraryRepository(directory: dir))
        let state = LibraryPanelHarness()
        let host = NSHostingView(rootView: LibraryPanelFixture(library: library, state: state))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(180))
        XCTAssertFalse(window.firstResponder is WritingTextView)
        (window.firstResponder as? NSTextInputClient)?.insertText("Search query", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(library.draft.buffer.text, "")
        state.open = false
        try await Task.sleep(for: .milliseconds(150))
        let view = try XCTUnwrap(window.firstResponder as? WritingTextView)
        XCTAssertTrue(view.isEditable)
        view.insertText("After drawer", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(library.draft.buffer.text, "After drawer")
        XCTAssertTrue(library.draft.flush())
    }

}


private final class LibraryPanelHarness: ObservableObject { @Published var open = true }
private struct LibraryPanelFixture: View {
    @ObservedObject var library: LibrarySession
    @ObservedObject var state: LibraryPanelHarness
    let appearance = ThemeStore(defaults: MemoryAppearancePreferences())
    var body: some View {
        EditorView(appearance: appearance, buffer: library.draft.buffer, draftSession: library.draft, library: library, previewLibrary: state.open).frame(width: 680, height: 620)
    }
}
