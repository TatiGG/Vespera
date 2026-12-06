import Foundation
import Combine

struct DraftRecord: Codable, Equatable {
    var version = 1
    var id: UUID
    var createdAt: Date
    var modifiedAt: Date
    var text: String
    var selectionLocation: Int
    var selectionLength: Int
    var letterAppearance: LetterAppearance? = nil
    var selection: NSRange {
        let start = min((text as NSString).length, max(0, selectionLocation))
        return NSRange(location: start, length: min((text as NSString).length - start, max(0, selectionLength)))
    }
}

protocol DraftPersistence {
    func load() throws -> DraftRecord?
    func save(_ record: DraftRecord) throws
}

enum DraftStorageError: LocalizedError {
    case unsupportedVersion(Int)
    var errorDescription: String? {
        switch self { case .unsupportedVersion(let version): return "Формат локального письма версии \(version) пока не поддерживается. Исходный файл не изменён." }
    }
}

/// Legacy stage B storage. Kept for safe, non-destructive migration into the library.
final class AtomicDraftStore: DraftPersistence {
    let directory: URL
    var fileURL: URL { directory.appendingPathComponent("CurrentDraft.json") }
    private let write: (Data, URL) throws -> Void
    init(directory: URL, write: @escaping (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }) {
        self.directory = directory
        self.write = write
    }
    static func applicationSupportDirectory() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false).appendingPathComponent("PlatenMac", isDirectory: true)
    }
    func load() throws -> DraftRecord? {
        let data: Data
        do { data = try Data(contentsOf: fileURL) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError { return nil }
        struct Envelope: Decodable { let version: Int }
        let decoder = JSONDecoder()
        let version = try decoder.decode(Envelope.self, from: data).version
        guard version == 1 else { throw DraftStorageError.unsupportedVersion(version) }
        return try decoder.decode(DraftRecord.self, from: data)
    }
    func save(_ record: DraftRecord) throws {
        let data = try JSONEncoder().encode(record)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Foundation writes a sibling temporary file, then atomically replaces the old file.
        try write(data, fileURL)
    }
}

private final class DraftIO {
    let store: DraftPersistence
    private let queue = DispatchQueue(label: "PlatenMac.local-draft", qos: .utility)
    init(store: DraftPersistence) { self.store = store }
    func load() throws -> DraftRecord? { try queue.sync { try store.load() } }
    func save(_ record: DraftRecord, completion: @escaping @MainActor (Result<Void, Error>) -> Void) {
        queue.async {
            let result = Result { try self.store.save(record) }
            DispatchQueue.main.async { completion(result) }
        }
    }
    func flush(_ record: DraftRecord) throws { try queue.sync { try store.save(record) } }
}

enum DraftSaveState: Equatable {
    case new, dirty, saving, saved(Date), failed(String), unavailable(String)
    var errorMessage: String? {
        switch self { case .failed(let message), .unavailable(let message): return message; default: return nil }
    }
    var title: String {
        switch self {
        case .new: return "Новый лист"
        case .dirty: return "Есть изменения"
        case .saving: return "Сохранение…"
        case .saved: return "Сохранено локально"
        case .failed: return "Не удалось сохранить"
        case .unavailable: return "Не удалось восстановить"
        }
    }
}

@MainActor
final class DraftSession: ObservableObject {
    let buffer: EditorBuffer
    @Published private(set) var state: DraftSaveState = .new
    private let io: DraftIO
    private let delay: Duration
    private var subscriptions: Set<AnyCancellable> = []
    private var debounce: Task<Void, Never>?
    private var restoring = false
    private var loaded = false
    private var revision = 0
    private var savedRevision = 0
    private var activeAttempt = UUID()
    private var current: DraftRecord
    var canEdit: Bool { loaded }

    init(store: DraftPersistence, debounceDelay: Duration = .milliseconds(350)) {
        buffer = EditorBuffer()
        io = DraftIO(store: store)
        delay = debounceDelay
        let now = Date()
        current = DraftRecord(id: UUID(), createdAt: now, modifiedAt: now, text: "", selectionLocation: 0, selectionLength: 0)
        restore()
        buffer.$text.dropFirst().sink { [weak self] text in
            guard let self else { return }
            self.changed(text: text, selection: self.buffer.selection, appearance: self.buffer.letterAppearance)
        }.store(in: &subscriptions)
        buffer.$letterAppearance.dropFirst().sink { [weak self] appearance in
            guard let self else { return }
            self.changed(text: self.buffer.text, selection: self.buffer.selection, appearance: appearance)
        }.store(in: &subscriptions)
        buffer.$selection.dropFirst().sink { [weak self] selection in
            guard let self else { return }
            self.changed(text: self.buffer.text, selection: selection, appearance: self.buffer.letterAppearance)
        }.store(in: &subscriptions)
    }
    private func restore() {
        restoring = true
        defer { restoring = false }
        do {
            if let record = try io.load() {
                current = record
                buffer.documentID = record.id
                buffer.text = record.text
                buffer.selection = record.selection
                buffer.letterAppearance = record.letterAppearance
                state = .saved(record.modifiedAt)
            } else { state = .new }
            loaded = true
        } catch {
            loaded = false
            state = .unavailable(error.localizedDescription)
        }
    }
    private func changed(text: String, selection: NSRange, appearance: LetterAppearance?) {
        guard loaded, !restoring else { return }
        guard text != current.text || selection.location != current.selectionLocation || selection.length != current.selectionLength || appearance != current.letterAppearance else { return }
        if text != current.text || appearance != current.letterAppearance { current.modifiedAt = Date() }
        current.letterAppearance = appearance?.validated()
        current.text = text
        current.selectionLocation = selection.location
        current.selectionLength = selection.length
        revision += 1
        activeAttempt = UUID() // An obsolete write must not claim that newer text is saved.
        state = .dirty
        debounce?.cancel()
        debounce = Task { [weak self, delay] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self else { return }
            self.saveNow()
        }
    }
    func saveNow() {
        guard loaded, revision != savedRevision else { return }
        debounce?.cancel()
        let snapshot = current, snapshotRevision = revision, attempt = UUID()
        activeAttempt = attempt
        state = .saving
        io.save(snapshot) { [weak self] result in
            guard let self, self.activeAttempt == attempt, self.revision == snapshotRevision else { return }
            switch result {
            case .success:
                self.savedRevision = snapshotRevision
                self.state = .saved(Date())
            case .failure(let error): self.state = .failed(error.localizedDescription)
            }
        }
    }
    /// Called synchronously by close/quit guards. Drains earlier queued writes before the latest snapshot.
    @discardableResult func flush() -> Bool {
        // A failed restore is read-only; closing it must not overwrite the source with an empty letter.
        guard loaded else { return true }
        buffer.commitNativeEditing()
        changed(text: buffer.text, selection: buffer.selection, appearance: buffer.letterAppearance)
        debounce?.cancel()
        activeAttempt = UUID()
        guard revision != savedRevision else { return true }
        do {
            try io.flush(current)
            savedRevision = revision
            state = .saved(Date())
            return true
        } catch {
            state = .failed(error.localizedDescription)
            return false
        }
    }
    /// Caller has flushed the old letter and atomically selected this already-saved record.
    func installRecord(_ record: DraftRecord) {
        debounce?.cancel()
        activeAttempt = UUID()
        restoring = true
        current = record
        revision = 0
        savedRevision = 0
        buffer.documentID = record.id
        buffer.text = record.text
        buffer.selection = record.selection
        buffer.letterAppearance = record.letterAppearance
        loaded = true
        state = .saved(record.modifiedAt)
        restoring = false
    }
    func retry() {
        if loaded { saveNow() } else { restore() }
    }
}
