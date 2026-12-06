import XCTest
import AppKit
import SwiftUI
@testable import PlatenMac

private enum FixtureFailure: Error { case diskFull, unreadable }
private final class ControlledDraftStore: DraftPersistence {
    private let lock = NSLock()
    private var record: DraftRecord?
    private var failRead = false
    private var failWrite = false
    private var blockNext = false
    private var attempts = 0
    let started = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
    var stored: DraftRecord? { get { lock.lock(); defer { lock.unlock() }; return record } set { lock.lock(); record = newValue; lock.unlock() } }
    var writeCount: Int { lock.lock(); defer { lock.unlock() }; return attempts }
    func fail(read: Bool = false, write: Bool = false) { lock.lock(); failRead = read; failWrite = write; lock.unlock() }
    func pauseNextWrite() { lock.lock(); blockNext = true; lock.unlock() }
    func load() throws -> DraftRecord? {
        lock.lock(); defer { lock.unlock() }
        if failRead { throw FixtureFailure.unreadable }
        return record
    }
    func save(_ record: DraftRecord) throws {
        lock.lock()
        let shouldBlock = blockNext
        blockNext = false
        attempts += 1
        lock.unlock()
        if shouldBlock { started.signal(); _ = resume.wait(timeout: .now() + 3) }
        lock.lock(); defer { lock.unlock() }
        if failWrite { throw FixtureFailure.diskFull }
        self.record = record
    }
}

final class DraftPersistenceTests: XCTestCase {
    private func fixtureDirectory() throws -> URL {
        // All filesystem fixtures stay inside this project, never in real Application Support.
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent("work/stage-B-tests/\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
    private func sample(_ text: String) -> DraftRecord {
        DraftRecord(id: UUID(), createdAt: Date(timeIntervalSince1970: 1000), modifiedAt: Date(timeIntervalSince1970: 2000), text: text, selectionLocation: (text as NSString).length, selectionLength: 0)
    }
    @MainActor private func awaitSave(_ session: DraftSession) async throws {
        for _ in 0..<200 {
            if case .saved = session.state { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Autosave did not finish: \(session.state)")
    }
    func testAtomicUnicodeRoundTripWithIdentityDatesAndSelection() throws {
        let directory = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AtomicDraftStore(directory: directory)
        XCTAssertNil(try store.load())
        let record = sample("Русский English 👩🏽‍💻 е\u{301}\n中文 🌹")
        try store.save(record)
        XCTAssertEqual(try AtomicDraftStore(directory: directory).load(), record)
        XCTAssertEqual(try XCTUnwrap(store.load()).selection.location, (record.text as NSString).length)
    }
    func testFailedAtomicReplacementPreservesPreviousFile() throws {
        let directory = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = AtomicDraftStore(directory: directory)
        let record = sample("Original Unicode 🌙")
        try original.save(record)
        let failing = AtomicDraftStore(directory: directory) { _, _ in throw FixtureFailure.diskFull }
        XCTAssertThrowsError(try failing.save(sample("Replacement")))
        XCTAssertEqual(try original.load(), record)
    }
    func testAtomicReadersNeverSeePartialJSON() throws {
        let directory = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = AtomicDraftStore(directory: directory)
        let first = sample(String(repeating: "Первый 🌹", count: 1000))
        let second = sample(String(repeating: "Second 🌙", count: 1000))
        try writer.save(first)
        let finished = expectation(description: "Atomic writes completed")
        DispatchQueue(label: "PlatenMac.tests.atomic-writer").async {
            defer { finished.fulfill() }
            for index in 0..<30 { do { try writer.save(index.isMultiple(of: 2) ? first : second) } catch { XCTFail("\(error)") } }
        }
        for _ in 0..<60 {
            let text = try XCTUnwrap(writer.load()).text
            XCTAssertTrue(text == first.text || text == second.text)
        }
        wait(for: [finished], timeout: 3)
    }
    @MainActor func testDebouncedAutosaveAndSessionRecreation() async throws {
        let directory = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AtomicDraftStore(directory: directory)
        let session = DraftSession(store: store, debounceDelay: .milliseconds(20))
        XCTAssertEqual(session.state, .new)
        session.buffer.text = "Автосохранение\nEnglish 👩🏽‍💻"
        session.buffer.selection = NSRange(location: 3, length: 2)
        try await awaitSave(session)
        let restored = DraftSession(store: AtomicDraftStore(directory: directory))
        XCTAssertEqual(restored.buffer.text, session.buffer.text)
        XCTAssertEqual(restored.buffer.selection, session.buffer.selection)
        XCTAssertTrue(restored.canEdit)
    }
    @MainActor func testImmediateCloseFlushBypassesDebounceAndPersistsEmptyText() throws {
        let directory = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = DraftSession(store: AtomicDraftStore(directory: directory), debounceDelay: .seconds(3600))
        session.buffer.text = "Последняя клавиша!"
        XCTAssertTrue(session.flush())
        XCTAssertEqual(try AtomicDraftStore(directory: directory).load()?.text, "Последняя клавиша!")
        session.buffer.text = ""
        XCTAssertTrue(session.flush())
        XCTAssertEqual(try AtomicDraftStore(directory: directory).load()?.text, "")
    }
    @MainActor func testSaveFailureIsDirtyAndRetryDoesNotLoseText() async throws {
        let store = ControlledDraftStore()
        store.fail(write: true)
        let session = DraftSession(store: store, debounceDelay: .seconds(3600))
        session.buffer.text = "Не потерять 🌹"
        XCTAssertFalse(session.flush())
        guard case .failed = session.state else { return XCTFail("A failed write must not show Saved") }
        XCTAssertNil(store.stored)
        XCTAssertEqual(session.buffer.text, "Не потерять 🌹")
        store.fail()
        session.retry()
        try await awaitSave(session)
        XCTAssertEqual(store.stored?.text, "Не потерять 🌹")
    }
    @MainActor func testCorruptAndUnsupportedFilesRemainUntouched() throws {
        for contents in [Data("broken JSON 🌹".utf8), Data("{\"version\":999}".utf8)] {
            let directory = try fixtureDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AtomicDraftStore(directory: directory)
            try contents.write(to: store.fileURL)
            let session = DraftSession(store: store)
            XCTAssertFalse(session.canEdit)
            guard case .unavailable = session.state else { return XCTFail("Restore error must be visible") }
            session.buffer.text = "Must not replace damaged source"
            XCTAssertTrue(session.flush()) // Read-only failed restore can safely close.
            XCTAssertEqual(try Data(contentsOf: store.fileURL), contents)
        }
    }
    @MainActor func testRestoreRetryAndSelectionClamping() {
        let store = ControlledDraftStore()
        store.fail(read: true)
        let session = DraftSession(store: store)
        XCTAssertFalse(session.canEdit)
        var record = sample("Hello")
        record.selectionLocation = Int.max
        record.selectionLength = Int.max
        store.stored = record
        store.fail()
        session.retry()
        XCTAssertTrue(session.canEdit)
        XCTAssertEqual(session.buffer.text, "Hello")
        XCTAssertEqual(session.buffer.selection, NSRange(location: 5, length: 0))
    }
    @MainActor func testStaleSaveCompletionCannotClaimNewerTextIsSaved() async throws {
        let store = ControlledDraftStore()
        let session = DraftSession(store: store, debounceDelay: .seconds(3600))
        store.pauseNextWrite()
        session.buffer.text = "Earlier"
        session.saveNow()
        XCTAssertEqual(store.started.wait(timeout: .now() + 2), .success)
        session.buffer.text = "Newest 🌹"
        store.resume.signal()
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(session.state, .dirty)
        XCTAssertTrue(session.flush())
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(store.stored?.text, "Newest 🌹")
        guard case .saved = session.state else { return XCTFail("Latest flush should be committed") }
    }
    @MainActor func testFlushDrainsQueuedOldWritesBeforeLatestSnapshot() async throws {
        let store = ControlledDraftStore()
        let session = DraftSession(store: store, debounceDelay: .seconds(3600))
        store.pauseNextWrite()
        session.buffer.text = "Old"
        session.saveNow()
        XCTAssertEqual(store.started.wait(timeout: .now() + 2), .success)
        session.buffer.text = "Latest"
        store.resume.signal()
        XCTAssertTrue(session.flush())
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(store.stored?.text, "Latest")
        guard case .saved = session.state else { return XCTFail("An obsolete callback changed the successful close state") }
    }
    @MainActor func testCloseGuardSavesNativeInputAndBlocksFailure() {
        _ = NSApplication.shared
        let store = ControlledDraftStore()
        let session = DraftSession(store: store, debounceDelay: .seconds(3600))
        let controller = WritingEditorController(buffer: session.buffer)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 50), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = controller.scrollView
        defer { window.contentView = nil }
        window.makeFirstResponder(controller.textView)
        controller.textView.insertText("Быстро закрыть 🌹", replacementRange: NSRange(location: NSNotFound, length: 0))
        var presented = false
        let guardDelegate = DraftWindowDelegate(session: session, original: nil) { _, _ in presented = true }
        XCTAssertTrue(guardDelegate.windowShouldClose(window))
        XCTAssertEqual(store.stored?.text, "Быстро закрыть 🌹")
        store.fail(write: true)
        controller.textView.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertFalse(guardDelegate.windowShouldClose(window))
        XCTAssertTrue(presented)
        XCTAssertEqual(store.stored?.text, "Быстро закрыть 🌹")
        XCTAssertEqual(session.buffer.text, "Быстро закрыть 🌹!")
    }
    @MainActor func testFlushCommitsMarkedTextAndIgnoresStaleMirroredWindow() {
        _ = NSApplication.shared
        let store = ControlledDraftStore()
        let session = DraftSession(store: store, debounceDelay: .seconds(3600))
        let first = WritingEditorController(buffer: session.buffer)
        let second = WritingEditorController(buffer: session.buffer)
        let one = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 50), styleMask: [.borderless], backing: .buffered, defer: false)
        let two = NSWindow(contentRect: one.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        one.contentView = first.scrollView; two.contentView = second.scrollView
        defer { one.contentView = nil; two.contentView = nil }
        one.makeFirstResponder(first.textView); two.makeFirstResponder(second.textView)
        first.textView.setMarkedText("中文", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(first.textView.hasMarkedText())
        XCTAssertEqual(second.textView.string, "")
        XCTAssertTrue(session.flush())
        XCTAssertFalse(first.textView.hasMarkedText())
        XCTAssertEqual(store.stored?.text, "中文")
        XCTAssertEqual(session.buffer.text, "中文")
    }
    @MainActor func testQuitGuardFlushesAndCancelsTerminationOnFailure() {
        _ = NSApplication.shared
        let store = ControlledDraftStore()
        let session = DraftSession(store: store, debounceDelay: .seconds(3600))
        let delegate = DraftAppDelegate()
        delegate.session = session
        var errorShown = false
        delegate.onFailure = { _ in errorShown = true }
        session.buffer.text = "Before Cmd+Q"
        store.fail(write: true)
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateCancel)
        XCTAssertTrue(errorShown)
        XCTAssertNil(store.stored)
        store.fail()
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateNow)
        XCTAssertEqual(store.stored?.text, "Before Cmd+Q")
    }
    @MainActor func testHostedWindowInstallsCloseGuardAndSavesFocusedNativeInput() async throws {
        _ = NSApplication.shared
        let directory = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let draft = DraftSession(store: AtomicDraftStore(directory: directory), debounceDelay: .seconds(3600))
        let launch = LaunchSession()
        launch.finished = true
        let host = NSHostingView(rootView: RootView().environmentObject(launch).environmentObject(ThemeStore(defaults: MemoryAppearancePreferences())).environmentObject(draft).frame(width: 680, height: 620))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 620), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        let textView = try XCTUnwrap(window.firstResponder as? WritingTextView)
        textView.insertText("Последний символ 🌹", replacementRange: NSRange(location: NSNotFound, length: 0))
        let closeGuard = try XCTUnwrap(window.delegate as? DraftWindowDelegate)
        XCTAssertTrue(closeGuard.windowShouldClose(window))
        let restored = DraftSession(store: AtomicDraftStore(directory: directory))
        XCTAssertEqual(restored.buffer.text, "Последний символ 🌹")
        XCTAssertEqual(restored.buffer.selection, textView.selectedRange())
    }
    @MainActor func testRestoredCursorIsVisibleAfterInitialWindowReflow() async throws {
        _ = NSApplication.shared
        let directory = try fixtureDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AtomicDraftStore(directory: directory)
        var record = sample(String(repeating: "A letter with enough words to wrap at the initial narrow text width. Письмо.\n", count: 300))
        record.selectionLocation = (record.text as NSString).length / 2
        try store.save(record)
        let draft = DraftSession(store: store)
        let launch = LaunchSession()
        launch.finished = true
        let host = NSHostingView(rootView: RootView().environmentObject(launch).environmentObject(ThemeStore(defaults: MemoryAppearancePreferences())).environmentObject(draft).frame(width: 1280, height: 900))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        let textView = try XCTUnwrap(window.firstResponder as? WritingTextView)
        let caret = try XCTUnwrap(textView.caretPosition())
        XCTAssertEqual(caret.utf16Index, record.selectionLocation)
        XCTAssertTrue(textView.visibleRect.contains(NSPoint(x: caret.x, y: caret.y)))
        XCTAssertEqual(draft.buffer.text, record.text)
    }
    @MainActor func testExistingWindowVetoIsPreserved() {
        _ = NSApplication.shared
        let store = ControlledDraftStore()
        let draft = DraftSession(store: store, debounceDelay: .seconds(3600))
        draft.buffer.text = "Keep open"
        let original = VetoWindowDelegate()
        let proxy = DraftWindowDelegate(session: draft, original: original) { _, _ in XCTFail("No error expected") }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        XCTAssertFalse(proxy.windowShouldClose(window))
        XCTAssertEqual(store.writeCount, 0)
        XCTAssertTrue(proxy.responds(to: #selector(NSWindowDelegate.windowDidResize(_:))))
    }

}


@MainActor private final class VetoWindowDelegate: NSObject, NSWindowDelegate {
    func windowShouldClose(_ sender: NSWindow) -> Bool { false }
    func windowDidResize(_ notification: Notification) {}
}
