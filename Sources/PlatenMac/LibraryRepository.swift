import Foundation

struct LibraryFolder: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    let createdAt: Date
    var parentID: UUID? = nil
}
struct LibraryDocument: Codable, Identifiable, Equatable {
    var id: UUID { draft.id }
    var title: String
    var folderID: UUID?
    var draft: DraftRecord
    var favorite: Bool? = nil
    var isFavorite: Bool { favorite == true }
    var characterCount: Int { draft.text.count }
}
struct LibraryArchive: Codable, Equatable {
    var version = 1
    var revision = 0
    var activeDocumentID: UUID
    var folders: [LibraryFolder]
    var documents: [LibraryDocument]
    var trash: [LibraryTrashEntry]? = nil
    var trashItems: [LibraryTrashEntry] { trash ?? [] }
    var activeDocument: LibraryDocument? { documents.first { $0.id == activeDocumentID } }
}

enum LibraryError: LocalizedError {
    case invalidFile, unsupportedVersion(Int), missingDocument, missingFolder, invalidName, duplicateFolder, nonemptyFolder, staleConfirmation, missingTrashItem
    var errorDescription: String? {
        switch self {
        case .missingTrashItem: return "Элемент больше не находится в корзине. Обновите Ящик."
        case .invalidFile: return "Не удалось прочитать структуру Ящика. Исходный файл не изменён."
        case .unsupportedVersion(let version): return "Версия Ящика \(version) пока не поддерживается. Исходный файл не изменён."
        case .missingDocument: return "Письмо больше не существует. Обновите Ящик."
        case .missingFolder: return "Папка больше не существует. Обновите Ящик."
        case .invalidName: return "Введите название от 1 до 120 символов."
        case .duplicateFolder: return "Папка с таким названием уже существует."
        case .nonemptyFolder: return "Сначала переместите или удалите вложенные письма и папки. Удалять можно только пустые папки."
        case .staleConfirmation: return "Письмо или папка изменились. Проверьте содержимое и подтвердите удаление ещё раз."
        }
    }
}

/// One atomic archive keeps text, names, folder membership, and the active ID consistent.
/// Names are JSON values; they never become filesystem paths.
final class LibraryRepository {
    private let directoryProvider: () throws -> URL
    private let writer: (Data, URL) throws -> Void
    private let lock = NSRecursiveLock()
    init(directory: URL, write: @escaping (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }) {
        directoryProvider = { directory }
        writer = write
    }
    init(directoryProvider: @escaping () throws -> URL) {
        self.directoryProvider = directoryProvider
        writer = { try $0.write(to: $1, options: .atomic) }
    }
    var fileURL: URL { get throws { try directoryProvider().appendingPathComponent("Library.json") } }
    func load() throws -> LibraryArchive {
        lock.lock(); defer { lock.unlock() }
        return try readOrMigrate()
    }
    private func readOrMigrate() throws -> LibraryArchive {
        let directory = try directoryProvider()
        let url = directory.appendingPathComponent("Library.json")
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            // Import stage B exactly once. Never fall back to an older draft when Library.json is damaged.
            let legacy = try AtomicDraftStore(directory: directory).load()
            let document: LibraryDocument
            if let legacy {
                let firstLine = legacy.text.components(separatedBy: .newlines).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                document = LibraryDocument(title: firstLine.map { String($0.trimmingCharacters(in: .whitespaces).prefix(60)) } ?? "Первое письмо", folderID: nil, draft: legacy)
            } else { document = Self.blankDocument(title: "Новый лист", folderID: nil) }
            let archive = LibraryArchive(activeDocumentID: document.id, folders: [], documents: [document])
            try persist(archive)
            return archive
        }
        struct Envelope: Decodable { let version: Int }
        let version = try JSONDecoder().decode(Envelope.self, from: data).version
        guard version == 1 || version == 2 else { throw LibraryError.unsupportedVersion(version) }
        let archive = try JSONDecoder().decode(LibraryArchive.self, from: data)
        try validate(archive)
        return archive
    }
    func validate(_ archive: LibraryArchive) throws {
        let folders = Set(archive.folders.map(\.id)), documents = Set(archive.documents.map(\.id))
        guard (archive.version == 1 || archive.version == 2), archive.revision >= 0, archive.revision < Int.max,
              folders.count == archive.folders.count, documents.count == archive.documents.count,
              documents.contains(archive.activeDocumentID),
              archive.folders.allSatisfy({ Self.validName($0.name) }),
              archive.documents.allSatisfy({ Self.validName($0.title) && $0.draft.version == 1 && ($0.folderID == nil || folders.contains($0.folderID!)) }) else { throw LibraryError.invalidFile }
        let trash = archive.trashItems
        let trashDocuments = trash.flatMap(\.documents), trashFolders = trash.flatMap(\.folders)
        guard Set(trash.map(\.id)).count == trash.count,
              Set(trashDocuments.map(\.id)).count == trashDocuments.count,
              Set(trashFolders.map(\.id)).count == trashFolders.count,
              Set(trashDocuments.map(\.id)).isDisjoint(with:documents),
              Set(trashFolders.map(\.id)).isDisjoint(with:folders),
              archive.version == 2 || (trash.isEmpty && archive.documents.allSatisfy { $0.favorite == nil }) else { throw LibraryError.invalidFile }
        for item in trash {
            guard item.deletedAt.timeIntervalSince1970.isFinite,
                  item.documents.allSatisfy({ Self.validName($0.title) && $0.draft.version == 1 }),
                  item.folders.allSatisfy({ Self.validName($0.name) }) else { throw LibraryError.invalidFile }
            if let root = item.rootFolderID {
                guard item.folders.contains(where:{$0.id == root}) else { throw LibraryError.invalidFile }
                let ids = Set(item.folders.map(\.id))
                guard item.folders.first(where:{$0.id == root})?.parentID.map({ !ids.contains($0) }) ?? true else { throw LibraryError.invalidFile }
                guard item.documents.allSatisfy({ $0.folderID.map(ids.contains) ?? false }) else { throw LibraryError.invalidFile }
                for folder in item.folders where folder.id != root {
                    var seen = Set<UUID>([folder.id]), parent = folder.parentID
                    while let id = parent, id != root {
                        guard ids.contains(id), seen.insert(id).inserted else { throw LibraryError.invalidFile }
                        parent = item.folders.first(where:{$0.id == id})?.parentID
                    }
                    guard parent == root else { throw LibraryError.invalidFile }
                }
            } else { guard item.folders.isEmpty, item.documents.count == 1 else { throw LibraryError.invalidFile } }
        }
        for folder in archive.folders {
            var visited = Set<UUID>([folder.id])
            var parent = folder.parentID
            while let id = parent {
                guard folders.contains(id), visited.insert(id).inserted else { throw LibraryError.invalidFile }
                parent = archive.folders.first(where: { $0.id == id })?.parentID
            }
            guard archive.folders.filter({ $0.name.caseInsensitiveCompare(folder.name) == .orderedSame }).count == 1 else { throw LibraryError.invalidFile }
        }
    }
    private func persist(_ archive: LibraryArchive) throws {
        try validate(archive)
        let data = try JSONEncoder().encode(archive)
        let directory = try directoryProvider()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try writer(data, directory.appendingPathComponent("Library.json"))
    }
    func transaction(_ mutation: (inout LibraryArchive) throws -> Void) throws -> LibraryArchive {
        lock.lock(); defer { lock.unlock() }
        var archive = try readOrMigrate()
        try mutation(&archive)
        archive.revision += 1
        try persist(archive)
        return archive
    }
    /// Called only after preview and explicit confirmation. Revision rejects stale saves.
    func replaceFromBackup(_ incoming: LibraryArchive, expectedRevision: Int, recovery: Data) throws -> (LibraryArchive, URL) {
        lock.lock(); defer { lock.unlock() }
        try validate(incoming)
        let current = try readOrMigrate()
        guard current.revision == expectedRevision, current.revision < Int.max - 1 else { throw LibraryError.staleConfirmation }
        let recoveryURL = try directoryProvider().appendingPathComponent("BeforeRestore-\(UUID().uuidString).platenbackup")
        try recovery.write(to: recoveryURL, options: .atomic)
        var replacement = incoming
        replacement.revision = current.revision + 1
        try persist(replacement)
        return (replacement, recoveryURL)
    }
    private static func validName(_ name: String) -> Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.count <= 120 }
    private static func name(_ value: String) throws -> String {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        guard validName(name) else { throw LibraryError.invalidName }
        return name
    }
    static func blankDocument(title: String, folderID: UUID?) -> LibraryDocument {
        let now = Date()
        return LibraryDocument(title: title, folderID: folderID, draft: DraftRecord(id: UUID(), createdAt: now, modifiedAt: now, text: "", selectionLocation: 0, selectionLength: 0))
    }
    func saveDraft(_ draft: DraftRecord) throws -> LibraryArchive {
        try transaction { archive in
            guard let index = archive.documents.firstIndex(where: { $0.id == draft.id }) else { throw LibraryError.missingDocument }
            archive.documents[index].draft = draft
        }
    }
    func selectDocument(_ id: UUID) throws -> LibraryArchive {
        try transaction { archive in
            guard archive.documents.contains(where: { $0.id == id }) else { throw LibraryError.missingDocument }
            archive.activeDocumentID = id
        }
    }
    func createDocument(in folderID: UUID?) throws -> LibraryArchive {
        try transaction { archive in
            if let folderID, !archive.folders.contains(where: { $0.id == folderID }) { throw LibraryError.missingFolder }
            var title = "Новый лист", suffix = 2
            while archive.documents.contains(where: { $0.folderID == folderID && $0.title == title }) { title = "Новый лист \(suffix)"; suffix += 1 }
            let document = Self.blankDocument(title: title, folderID: folderID)
            archive.documents.append(document)
            archive.activeDocumentID = document.id
        }
    }
    func createFolder(named value: String, in parentID: UUID? = nil) throws -> LibraryArchive {
        let name = try Self.name(value)
        return try transaction { archive in
            guard !archive.folders.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { throw LibraryError.duplicateFolder }
            if let parentID, !archive.folders.contains(where: { $0.id == parentID }) { throw LibraryError.missingFolder }
            archive.folders.append(LibraryFolder(id: UUID(), name: name, createdAt: Date(), parentID: parentID))
        }
    }
    func renameDocument(_ id: UUID, to value: String) throws -> LibraryArchive {
        let name = try Self.name(value)
        return try transaction { archive in
            guard let index = archive.documents.firstIndex(where: { $0.id == id }) else { throw LibraryError.missingDocument }
            archive.documents[index].title = name
        }
    }
    func renameFolder(_ id: UUID, to value: String) throws -> LibraryArchive {
        let name = try Self.name(value)
        return try transaction { archive in
            guard let index = archive.folders.firstIndex(where: { $0.id == id }) else { throw LibraryError.missingFolder }
            guard !archive.folders.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { throw LibraryError.duplicateFolder }
            archive.folders[index].name = name
        }
    }
    func moveDocument(_ id: UUID, to folderID: UUID?) throws -> LibraryArchive {
        try transaction { archive in
            guard let index = archive.documents.firstIndex(where: { $0.id == id }) else { throw LibraryError.missingDocument }
            if let folderID, !archive.folders.contains(where: { $0.id == folderID }) { throw LibraryError.missingFolder }
            archive.documents[index].folderID = folderID
        }
    }
    func deleteDocument(confirmed expected: LibraryDocument) throws -> LibraryArchive {
        try transaction { archive in
            guard let actual = archive.documents.first(where: { $0.id == expected.id }) else { throw LibraryError.missingDocument }
            guard actual.title == expected.title, actual.folderID == expected.folderID,
                  actual.draft.text == expected.draft.text, actual.draft.modifiedAt == expected.draft.modifiedAt else { throw LibraryError.staleConfirmation }
            guard actual.favorite == expected.favorite, actual.draft.letterAppearance == expected.draft.letterAppearance else { throw LibraryError.staleConfirmation }
            archive.trash = archive.trashItems + [LibraryTrashEntry(rootFolderID:nil,folders:[],documents:[actual])]
            archive.documents.removeAll { $0.id == expected.id }
            Self.ensureActiveDocument(&archive)
            archive.version = 2
        }
    }
    func deleteFolder(confirmed expected: LibraryFolder) throws -> LibraryArchive {
        try transaction { archive in
            guard let actual = archive.folders.first(where: { $0.id == expected.id }) else { throw LibraryError.missingFolder }
            guard actual.name == expected.name else { throw LibraryError.staleConfirmation }
            guard !archive.documents.contains(where: { $0.folderID == expected.id }), !archive.folders.contains(where: { $0.parentID == expected.id }) else { throw LibraryError.nonemptyFolder }
            archive.trash = archive.trashItems + [LibraryTrashEntry(rootFolderID:actual.id,folders:[actual],documents:[])]
            archive.folders.removeAll { $0.id == expected.id }
            archive.version = 2
        }
    }
}
