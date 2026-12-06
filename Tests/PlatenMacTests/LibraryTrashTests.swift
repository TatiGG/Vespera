import XCTest
@testable import PlatenMac

@MainActor final class LibraryTrashTests: XCTestCase {
    private func directory() throws -> URL {
        var root = URL(fileURLWithPath:#filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent("work/trash-tests/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        return directory
    }
    func testFavoritePersistsAndAutosaveKeepsMetadata() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let repo = LibraryRepository(directory:dir)
        var archive = try repo.load()
        let id = archive.activeDocumentID
        archive = try repo.setFavorite(id,enabled:true)
        XCTAssertEqual(archive.version,2)
        var draft = try XCTUnwrap(archive.activeDocument?.draft)
        draft.text = "Привет Hello 🌹"
        _ = try repo.saveDraft(draft)
        XCTAssertTrue(try XCTUnwrap(repo.load().activeDocument).isFavorite)
        archive = try repo.setFavorite(id,enabled:false)
        XCTAssertFalse(try XCTUnwrap(archive.activeDocument).isFavorite)
        XCTAssertFalse(try XCTUnwrap(repo.load().activeDocument).isFavorite)
    }
    func testConfirmedTrashPreservesEveryFieldAndSurvivesRestart() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let library = LibrarySession(repository:LibraryRepository(directory:dir))
        let id = try XCTUnwrap(library.activeDocumentID)
        library.draft.buffer.text = "Письмо 👩🏽‍💻 е\u{301}\nEnglish"
        library.draft.buffer.letterAppearance = LetterAppearance(paperStyle:.burgundy,inkColor:.gold,frameStyle:.roses)
        XCTAssertTrue(library.setFavorite(id,enabled:true))
        XCTAssertTrue(library.renameDocument(id,to:"Saved letter"))
        let original = try XCTUnwrap(library.archive?.activeDocument)
        let request = try XCTUnwrap(library.requestDocumentDeletion(id))
        library.cancelDeletion()
        XCTAssertFalse(library.confirmDeletion(request.id))
        XCTAssertTrue(library.documents.contains { $0.id == id })
        let confirmed = try XCTUnwrap(library.requestDocumentDeletion(id))
        XCTAssertTrue(library.confirmDeletion(confirmed.id))
        XCTAssertFalse(library.confirmDeletion(confirmed.id))
        let restored = LibrarySession(repository:LibraryRepository(directory:dir))
        let item = try XCTUnwrap(restored.archive?.trashItems.first)
        XCTAssertEqual(item.documents,[original])
        XCTAssertFalse(restored.documents.contains { $0.id == id })
        XCTAssertNotEqual(restored.activeDocumentID,id)
        XCTAssertTrue(restored.restoreTrash(item.id))
        XCTAssertEqual(restored.documents.first(where:{$0.id == id}),original)
        XCTAssertTrue(restored.archive?.trashItems.isEmpty == true)
    }
    func testNestedFolderTreeRestoreRenamesConflictsWithoutOverwriting() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let library = LibrarySession(repository:LibraryRepository(directory:dir))
        XCTAssertTrue(library.createFolder(named:"Letters"))
        let parent = try XCTUnwrap(library.folders.first)
        XCTAssertTrue(library.createFolder(named:"Child",in:parent.id))
        let child = try XCTUnwrap(library.folders.first(where:{$0.parentID == parent.id}))
        XCTAssertTrue(library.createDocument(in:child.id))
        let id = try XCTUnwrap(library.activeDocumentID)
        library.draft.buffer.text = "Nested text 🌹"
        library.draft.buffer.letterAppearance = LetterAppearance(paperStyle:.cream,frameStyle:.victorian)
        XCTAssertTrue(library.draft.flush())
        let request = try XCTUnwrap(library.requestFolderDeletion(parent.id))
        XCTAssertTrue(library.confirmDeletion(request.id))
        XCTAssertTrue(library.folders.isEmpty)
        let item = try XCTUnwrap(library.archive?.trashItems.first)
        XCTAssertEqual(item.folders.count,2)
        XCTAssertEqual(item.documents.first?.id,id)
        XCTAssertTrue(library.createFolder(named:"Letters"))
        XCTAssertTrue(library.createFolder(named:"Child"))
        XCTAssertTrue(library.restoreTrash(item.id))
        let restoredParent = try XCTUnwrap(library.folders.first(where:{$0.id == parent.id}))
        let restoredChild = try XCTUnwrap(library.folders.first(where:{$0.id == child.id}))
        XCTAssertNotEqual(restoredParent.name,"Letters")
        XCTAssertNotEqual(restoredChild.name,"Child")
        XCTAssertEqual(restoredChild.parentID,parent.id)
        XCTAssertEqual(library.documents.first(where:{$0.id == id})?.folderID,child.id)
        XCTAssertEqual(library.documents.first(where:{$0.id == id})?.draft.text,"Nested text 🌹")
        XCTAssertEqual(library.documents.first(where:{$0.id == id})?.draft.letterAppearance?.frameStyle,.victorian)
        XCTAssertEqual(library.folders.filter {$0.name == "Letters"}.count,1)
    }
    func testRestoreMissingParentGoesToRootAndResolvesDocumentTitleConflict() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let repo = LibraryRepository(directory:dir)
        var archive = try repo.createFolder(named:"Parent")
        let parent = try XCTUnwrap(archive.folders.first)
        archive = try repo.createDocument(in:parent.id)
        let doc = try XCTUnwrap(archive.activeDocument)
        archive = try repo.deleteDocument(confirmed:doc)
        let item = try XCTUnwrap(archive.trashItems.first)
        _ = try repo.deleteFolder(confirmed:parent)
        _ = try repo.renameDocument(archive.activeDocumentID,to:doc.title)
        archive = try repo.restoreTrash(item.id)
        let restored = try XCTUnwrap(archive.documents.first(where:{$0.id == doc.id}))
        XCTAssertNil(restored.folderID)
        XCTAssertNotEqual(restored.title,doc.title)
    }
    func testPermanentDeletionNeedsSeparateOneShotConfirmation() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let library = LibrarySession(repository:LibraryRepository(directory:dir))
        let request = try XCTUnwrap(library.requestDocumentDeletion(try XCTUnwrap(library.activeDocumentID)))
        XCTAssertTrue(library.confirmDeletion(request.id))
        let item = try XCTUnwrap(library.archive?.trashItems.first)
        let permanent = try XCTUnwrap(library.requestPermanentDeletion(item.id))
        XCTAssertTrue(permanent.isPermanent)
        library.cancelDeletion()
        XCTAssertFalse(library.confirmDeletion(permanent.id))
        XCTAssertEqual(library.archive?.trashItems.count,1)
        let confirmed = try XCTUnwrap(library.requestPermanentDeletion(item.id))
        XCTAssertTrue(library.confirmDeletion(confirmed.id))
        XCTAssertFalse(library.confirmDeletion(confirmed.id))
        XCTAssertTrue(try LibraryRepository(directory:dir).load().trashItems.isEmpty)
    }
    func testFailedTrashAndFailedRestoreLeaveArchiveBytesUnchanged() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let repo = LibraryRepository(directory:dir)
        let archive = try repo.load()
        let before = try Data(contentsOf:repo.fileURL)
        let failed = LibraryRepository(directory:dir,write:{_,_ in throw CocoaError(.fileWriteOutOfSpace)})
        XCTAssertThrowsError(try failed.deleteDocument(confirmed:try XCTUnwrap(archive.activeDocument)))
        XCTAssertTrue(try Data(contentsOf:repo.fileURL) == before)
        let trashed = try repo.deleteDocument(confirmed:try XCTUnwrap(archive.activeDocument))
        let item = try XCTUnwrap(trashed.trashItems.first)
        let trashBytes = try Data(contentsOf:repo.fileURL)
        XCTAssertThrowsError(try failed.restoreTrash(item.id))
        XCTAssertThrowsError(try failed.permanentlyDeleteTrash(confirmed:item))
        XCTAssertTrue(try Data(contentsOf:repo.fileURL) == trashBytes)
        XCTAssertThrowsError(try repo.saveDraft(try XCTUnwrap(item.documents.first).draft))
    }
    func testOldArchiveDefaultsAndSearchScopesExcludeTrash() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let repo = LibraryRepository(directory:dir)
        let archive = try repo.load()
        XCTAssertEqual(archive.version,1)
        XCTAssertTrue(archive.trashItems.isEmpty)
        XCTAssertFalse(try XCTUnwrap(archive.activeDocument).isFavorite)
        let favorite = try repo.setFavorite(archive.activeDocumentID,enabled:true)
        let live = try LibrarySearchEngine.search(documents:favorite.documents,folders:[],query:"",location:.favorites,sort:.modified)
        XCTAssertEqual(live.documents.count,1)
        let trashed = try repo.deleteDocument(confirmed:try XCTUnwrap(favorite.activeDocument))
        let favorites = try LibrarySearchEngine.search(documents:trashed.documents,folders:[],query:"",location:.favorites,sort:.modified,trash:trashed.trashItems)
        XCTAssertTrue(favorites.documents.isEmpty)
        let trash = try LibrarySearchEngine.search(documents:trashed.documents,folders:[],query:"",location:.trash,sort:.modified,trash:trashed.trashItems)
        XCTAssertEqual(trash.trashEntries.count,1)
        XCTAssertTrue(trash.documents.first?.isFavorite == true)
    }
    func testFolderRestoresToRootWhenItsFormerParentIsAlsoTrashed() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let library = LibrarySession(repository:LibraryRepository(directory:dir))
        XCTAssertTrue(library.createFolder(named:"Parent"))
        let parent = try XCTUnwrap(library.folders.first)
        XCTAssertTrue(library.createFolder(named:"Child",in:parent.id))
        let child = try XCTUnwrap(library.folders.first(where:{$0.parentID == parent.id}))
        XCTAssertTrue(library.createDocument(in:child.id))
        library.draft.buffer.text = "Keep me"
        let childRequest = try XCTUnwrap(library.requestFolderDeletion(child.id))
        XCTAssertTrue(library.confirmDeletion(childRequest.id))
        let childItem = try XCTUnwrap(library.archive?.trashItems.first)
        let parentRequest = try XCTUnwrap(library.requestFolderDeletion(parent.id))
        XCTAssertTrue(library.confirmDeletion(parentRequest.id))
        XCTAssertTrue(library.restoreTrash(childItem.id))
        XCTAssertNil(library.folders.first(where:{$0.id == child.id})?.parentID)
        XCTAssertEqual(library.documents.first(where:{$0.folderID == child.id})?.draft.text,"Keep me")
    }
    func testPermanentConfirmationCannotDeleteAnAlreadyRestoredItem() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let library = LibrarySession(repository:LibraryRepository(directory:dir))
        let id = try XCTUnwrap(library.activeDocumentID)
        let request = try XCTUnwrap(library.requestDocumentDeletion(id))
        XCTAssertTrue(library.confirmDeletion(request.id))
        let item = try XCTUnwrap(library.archive?.trashItems.first)
        let permanent = try XCTUnwrap(library.requestPermanentDeletion(item.id))
        XCTAssertTrue(library.restoreTrash(item.id))
        XCTAssertFalse(library.confirmDeletion(permanent.id))
        XCTAssertTrue(library.documents.contains {$0.id == id})
        XCTAssertNil(library.pendingDeletion)
    }
    func testCorruptTrashNeverRewritesOriginalFile() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let repo = LibraryRepository(directory:dir)
        var archive = try repo.load()
        archive.version = 2
        archive.trash = [LibraryTrashEntry(rootFolderID:nil,folders:[],documents:archive.documents)]
        let data = try JSONEncoder().encode(archive)
        try data.write(to:repo.fileURL)
        XCTAssertThrowsError(try repo.load())
        XCTAssertTrue(try Data(contentsOf:repo.fileURL) == data)
    }
}
