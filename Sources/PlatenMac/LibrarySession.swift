import Foundation

private final class LibraryDraftStore: DraftPersistence {
    let repository: LibraryRepository
    var onSave: (@MainActor (LibraryArchive) -> Void)?
    init(repository: LibraryRepository) { self.repository = repository }
    func load() throws -> DraftRecord? { try repository.load().activeDocument?.draft }
    func save(_ record: DraftRecord) throws {
        let archive = try repository.saveDraft(record)
        DispatchQueue.main.async { [weak self] in self?.onSave?(archive) }
    }
}

struct LibraryDeletionRequest: Identifiable {
    enum Target { case document(LibraryDocument), folder(LibraryFolder), trash(LibraryTrashEntry) }
    let id = UUID()
    let target: Target
    var folderContents: LibraryTrashEntry? = nil
    var isPermanent: Bool { if case .trash = target { return true }; return false }
    var confirmLabel: String { isPermanent ? "Удалить навсегда" : "В корзину" }
    var title: String {
        switch target { case .trash(let item): return "Удалить навсегда «\(item.title)»?"; case .document(let document): return "В корзину «\(document.title)»?"; case .folder(let folder): return "В корзину папку «\(folder.name)»?" }
    }
    var message: String {
        switch target {
        case .trash: return "Элемент и его содержимое будут удалены окончательно. Это действие нельзя отменить."
        case .document: return "Письмо можно будет восстановить из корзины вместе с его оформлением."
        case .folder: return "Папка, вложенные папки и письма переместятся в корзину вместе. Их можно восстановить."
        }
    }
}

@MainActor
final class LibrarySession: ObservableObject {
    @Published private(set) var restorationID = UUID()
    let draft: DraftSession
    let repository: LibraryRepository
    @Published private(set) var archive: LibraryArchive?
    @Published private(set) var errorMessage: String?
    private(set) var pendingDeletion: LibraryDeletionRequest?
    var documents: [LibraryDocument] { archive?.documents.sorted { $0.draft.modifiedAt > $1.draft.modifiedAt } ?? [] }
    var folders: [LibraryFolder] { archive?.folders.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } ?? [] }
    var activeDocumentID: UUID? { archive?.activeDocumentID }
    var canManage: Bool { archive != nil && draft.canEdit }

    init(repository: LibraryRepository, debounceDelay: Duration = .milliseconds(350)) {
        self.repository = repository
        let adapter = LibraryDraftStore(repository: repository)
        draft = DraftSession(store: adapter, debounceDelay: debounceDelay)
        do { archive = try repository.load() }
        catch { archive = nil; errorMessage = error.localizedDescription }
        adapter.onSave = { [weak self] archive in self?.publish(archive) }
    }
    static func production() -> LibrarySession {
        LibrarySession(repository: LibraryRepository(directoryProvider: AtomicDraftStore.applicationSupportDirectory))
    }
    private func publish(_ archive: LibraryArchive) {
        // Queued autosave callbacks may arrive after a rename/move/select transaction.
        guard self.archive == nil || archive.revision >= self.archive!.revision else { return }
        self.archive = archive
    }
    func clearError() { errorMessage = nil }
    @discardableResult func refresh() -> Bool {
        guard draft.flush() else { errorMessage = draft.state.errorMessage; return false }
        do {
            let archive = try repository.load()
            publish(archive)
            if !draft.canEdit, let record = archive.activeDocument?.draft { draft.installRecord(record) }
            errorMessage = nil
            return true
        } catch { errorMessage = error.localizedDescription; return false }
    }
    @discardableResult private func perform(_ operation: () throws -> LibraryArchive) -> Bool {
        guard canManage else { errorMessage = draft.state.errorMessage ?? LibraryError.invalidFile.localizedDescription; return false }
        guard draft.flush() else { errorMessage = draft.state.errorMessage; return false }
        do {
            let previous = archive?.activeDocumentID
            let updated = try operation()
            publish(updated)
            if updated.activeDocumentID != previous, let record = updated.activeDocument?.draft {
                draft.installRecord(record)
                draft.buffer.requestFocus()
            }
            errorMessage = nil
            return true
        } catch { errorMessage = error.localizedDescription; return false }
    }
    @discardableResult func openDocument(_ id: UUID) -> Bool {
        perform { try repository.selectDocument(id) }
    }
    @discardableResult func createDocument(in folderID: UUID? = nil) -> Bool {
        perform { try repository.createDocument(in: folderID) }
    }
    @discardableResult func createFolder(named name: String, in parentID: UUID? = nil) -> Bool {
        perform { try repository.createFolder(named: name, in: parentID) }
    }
    @discardableResult func renameDocument(_ id: UUID, to name: String) -> Bool {
        perform { try repository.renameDocument(id, to: name) }
    }
    @discardableResult func renameFolder(_ id: UUID, to name: String) -> Bool {
        perform { try repository.renameFolder(id, to: name) }
    }
    @discardableResult func moveDocument(_ id: UUID, to folderID: UUID?) -> Bool {
        perform { try repository.moveDocument(id, to: folderID) }
    }
    func requestDocumentDeletion(_ id: UUID) -> LibraryDeletionRequest? {
        guard refresh() else { return nil }
        guard let document = archive?.documents.first(where: { $0.id == id }) else { errorMessage = LibraryError.missingDocument.localizedDescription; return nil }
        let request = LibraryDeletionRequest(target: .document(document))
        pendingDeletion = request
        return request
    }
    func requestFolderDeletion(_ id: UUID) -> LibraryDeletionRequest? {
        guard refresh() else { return nil }
        guard let folder = archive?.folders.first(where: { $0.id == id }) else { errorMessage = LibraryError.missingFolder.localizedDescription; return nil }
        guard let archive else { return nil }
        var request = LibraryDeletionRequest(target: .folder(folder))
        request.folderContents = LibraryTrashEntry.folder(id,archive:archive)
        pendingDeletion = request
        return request
    }
    @discardableResult func setFavorite(_ id: UUID, enabled: Bool) -> Bool {
        perform { try repository.setFavorite(id,enabled:enabled) }
    }
    @discardableResult func restoreTrash(_ id: UUID) -> Bool {
        perform { try repository.restoreTrash(id) }
    }
    func requestPermanentDeletion(_ id: UUID) -> LibraryDeletionRequest? {
        guard refresh(), let item = archive?.trashItems.first(where:{$0.id == id}) else { return nil }
        let request = LibraryDeletionRequest(target:.trash(item))
        pendingDeletion = request
        return request
    }
    func restoreBackup(_ incoming: LibraryArchive, expectedRevision: Int, recovery: Data) throws -> URL {
        guard draft.flush() else { throw BackupError.saveFailed }
        let (updated, recoveryURL) = try repository.replaceFromBackup(incoming, expectedRevision: expectedRevision, recovery: recovery)
        pendingDeletion = nil
        publish(updated)
        draft.buffer.invalidateNativeEditors()
        if let record = updated.activeDocument?.draft { draft.installRecord(record) }
        restorationID = UUID() // Rebuild native editor and clear history even when a backup has the same document ID.
        errorMessage = nil
        return recoveryURL
    }
    func cancelDeletion() { pendingDeletion = nil }
    @discardableResult func confirmDeletion(_ token: UUID) -> Bool {
        guard let request = pendingDeletion, request.id == token else { errorMessage = LibraryError.staleConfirmation.localizedDescription; return false }
        pendingDeletion = nil // Confirmation is one-shot, including I/O failures.
        return perform {
            switch request.target {
            case .document(let document): return try repository.deleteDocument(confirmed: document)
            case .folder: guard let contents = request.folderContents else { throw LibraryError.staleConfirmation }; return try repository.trashFolder(confirmed: contents)
            case .trash(let item): return try repository.permanentlyDeleteTrash(confirmed: item)
            }
        }
    }
}
