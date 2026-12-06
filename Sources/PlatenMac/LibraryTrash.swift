import Foundation

struct LibraryTrashEntry: Codable, Equatable, Identifiable {
    var id = UUID()
    var deletedAt = Date()
    var rootFolderID: UUID?
    var folders: [LibraryFolder]
    var documents: [LibraryDocument]
    var title: String { folders.first(where:{$0.id == rootFolderID})?.name ?? documents.first?.title ?? "Пустая папка" }
    var isFolder: Bool { rootFolderID != nil }
    static func folder(_ id: UUID, archive: LibraryArchive) -> Self {
        let ids = LibraryFolderTree(folders:archive.folders).descendants(including:id)
        return Self(rootFolderID:id,folders:archive.folders.filter { ids.contains($0.id) },documents:archive.documents.filter { $0.folderID.map(ids.contains) ?? false })
    }
}

extension LibraryRepository {
    func setFavorite(_ id: UUID, enabled: Bool) throws -> LibraryArchive {
        try transaction { archive in
            guard let index = archive.documents.firstIndex(where:{$0.id == id}) else { throw LibraryError.missingDocument }
            archive.documents[index].favorite = enabled
            archive.version = 2
        }
    }
    func trashFolder(confirmed expected: LibraryTrashEntry) throws -> LibraryArchive {
        try transaction { archive in
            guard let root = expected.rootFolderID, archive.folders.contains(where:{$0.id == root}) else { throw LibraryError.missingFolder }
            let actual = LibraryTrashEntry.folder(root,archive:archive)
            guard actual.folders == expected.folders, actual.documents == expected.documents else { throw LibraryError.staleConfirmation }
            let folderIDs = Set(actual.folders.map(\.id)), docIDs = Set(actual.documents.map(\.id))
            archive.trash = archive.trashItems + [actual]
            archive.folders.removeAll { folderIDs.contains($0.id) }
            archive.documents.removeAll { docIDs.contains($0.id) }
            Self.ensureActiveDocument(&archive)
            archive.version = 2
        }
    }
    func restoreTrash(_ id: UUID) throws -> LibraryArchive {
        try transaction { archive in
            guard let item = archive.trashItems.first(where:{$0.id == id}) else { throw LibraryError.missingTrashItem }
            var folders = item.folders
            for index in folders.indices {
                folders[index].name = Self.restoredName(folders[index].name,existing:archive.folders.map(\.name)+folders.prefix(index).map(\.name))
                if folders[index].id == item.rootFolderID, let parent = folders[index].parentID, !archive.folders.contains(where:{$0.id == parent}) { folders[index].parentID = nil }
            }
            archive.folders += folders
            for var document in item.documents {
                if let parent = document.folderID, !archive.folders.contains(where:{$0.id == parent}) { document.folderID = nil }
                document.title = Self.restoredName(document.title,existing:archive.documents.filter { $0.folderID == document.folderID }.map(\.title))
                archive.documents.append(document)
            }
            archive.trash = archive.trashItems.filter { $0.id != id }
        }
    }
    func permanentlyDeleteTrash(confirmed expected: LibraryTrashEntry) throws -> LibraryArchive {
        try transaction { archive in
            guard let actual = archive.trashItems.first(where:{$0.id == expected.id}), actual == expected else { throw LibraryError.staleConfirmation }
            archive.trash = archive.trashItems.filter { $0.id != expected.id }
        }
    }
    static func restoredName(_ name: String, existing: [String]) -> String {
        var candidate = name, index = 2
        while existing.contains(where:{$0.caseInsensitiveCompare(candidate) == .orderedSame}) {
            let suffix = " (восстановлено \(index))"
            candidate = String(name.prefix(max(1,120-suffix.count)))+suffix
            index += 1
        }
        return candidate
    }
    static func ensureActiveDocument(_ archive: inout LibraryArchive) {
        if archive.documents.isEmpty { archive.documents = [blankDocument(title:"Новый лист",folderID:nil)] }
        if !archive.documents.contains(where:{$0.id == archive.activeDocumentID}) { archive.activeDocumentID = archive.documents[0].id }
    }
}
