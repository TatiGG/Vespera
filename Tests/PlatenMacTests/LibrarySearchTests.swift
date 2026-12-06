import XCTest
import AppKit
import SwiftUI
@testable import PlatenMac

@MainActor final class LibrarySearchTests: XCTestCase {
    private func document(_ title: String, text: String, folder: UUID? = nil, created: Double = 1, modified: Double = 1) -> LibraryDocument {
        LibraryDocument(title:title,folderID:folder,draft:DraftRecord(id:UUID(),createdAt:Date(timeIntervalSince1970:created),modifiedAt:Date(timeIntervalSince1970:modified),text:text,selectionLocation:0,selectionLength:0,letterAppearance:LetterAppearance(paperStyle:.parchment,inkColor:.wine,frameStyle:.roses)))
    }
    private func directory() throws -> URL {
        var root = URL(fileURLWithPath:#filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("work/library-search-tests/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true)
        return url
    }
    private func wait(_ search: LibrarySearchController) async throws {
        for _ in 0..<1000 {
            if !search.isSearching { return }
            try await Task.sleep(for:.milliseconds(5))
        }
        XCTFail("Search did not finish")
    }
    func testSearchMatchesRussianEnglishTitlesContentAndCanonicalUnicode() throws {
        let documents = [document("Письмо другу",text:"Hello, café 👩🏽‍💻"),document("Notes",text:"ПРИВЕТ, вечерний сад"),document("Other",text:"Nothing")]
        for (query,index) in [("другу",0),("HELLO",0),("ПРИВЕТ",1),("notes",1),("cafe\u{301}",0),("👩🏽‍💻",0)] {
            let result = try LibrarySearchEngine.search(documents:documents,folders:[],query:query,location:.all,sort:.modified)
            XCTAssertEqual(result.documents.map(\.id),[documents[index].id])
            XCTAssertEqual(result.characterCounts[documents[index].id],documents[index].draft.text.count)
        }
        XCTAssertTrue(try LibrarySearchEngine.search(documents:documents,folders:[],query:"missing",location:.all,sort:.modified).documents.isEmpty)
        XCTAssertEqual(try LibrarySearchEngine.search(documents:documents,folders:[],query:"  \n",location:.all,sort:.modified).documents.count,3)
    }
    func testRecursiveFolderScopeAndCountsExcludeOtherBranches() throws {
        let a = LibraryFolder(id:UUID(),name:"Письма",createdAt:Date())
        let b = LibraryFolder(id:UUID(),name:"Вложенные",createdAt:Date(),parentID:a.id)
        let c = LibraryFolder(id:UUID(),name:"Глубже",createdAt:Date(),parentID:b.id)
        let other = LibraryFolder(id:UUID(),name:"Other",createdAt:Date())
        let docs = [document("Root",text:"needle"),document("A",text:"needle",folder:a.id),document("B",text:"needle",folder:b.id),document("C",text:"needle",folder:c.id),document("Other",text:"needle",folder:other.id)]
        let result = try LibrarySearchEngine.search(documents:docs,folders:[c,other,b,a],query:"needle",location:.folder(a.id),sort:.alphabetical)
        XCTAssertEqual(Set(result.documents.map(\.id)),Set(docs[1...3].map(\.id)))
        XCTAssertEqual(result.folderCounts[a.id],3)
        XCTAssertEqual(result.folderCounts[b.id],2)
        XCTAssertEqual(result.folderCounts[c.id],1)
        XCTAssertEqual(result.rootCount,1)
        XCTAssertEqual(result.totalCount,5)
        XCTAssertEqual(result.folders.first(where:{$0.id == c.id})?.depth,2)
        let root = try LibrarySearchEngine.search(documents:docs,folders:[a,b,c,other],query:"needle",location:.root,sort:.modified)
        XCTAssertEqual(root.documents.map(\.id),[docs[0].id])
    }
    func testAllThreeSortsAndStableTieBreaking() throws {
        let docs = [document("Beta",text:"",created:1,modified:3),document("Alpha",text:"",created:3,modified:1),document("Gamma",text:"",created:2,modified:2)]
        func titles(_ sort: LibrarySortOrder) throws -> [String] { try LibrarySearchEngine.search(documents:docs,folders:[],query:"",location:.all,sort:sort).documents.map(\.title) }
        XCTAssertEqual(try titles(.modified),["Beta","Gamma","Alpha"])
        XCTAssertEqual(try titles(.created),["Alpha","Gamma","Beta"])
        XCTAssertEqual(try titles(.alphabetical),["Alpha","Beta","Gamma"])
        let russian = [document("Язык",text:""),document("Бета",text:""),document("Альфа",text:"")]
        XCTAssertEqual(try LibrarySearchEngine.search(documents:russian,folders:[],query:"",location:.all,sort:.alphabetical).documents.map(\.title),["Альфа","Бета","Язык"])
        let tied = [document("Same",text:"1"),document("Same",text:"2")]
        let a = try LibrarySearchEngine.search(documents:tied,folders:[],query:"",location:.all,sort:.modified)
        let b = try LibrarySearchEngine.search(documents:tied.reversed(),folders:[],query:"",location:.all,sort:.modified)
        XCTAssertEqual(a.documents.map(\.id),b.documents.map(\.id))
    }
    func testSortPersistsAndInvalidPreferenceFallsBackSafely() {
        let preferences = MemoryAppearancePreferences()
        let first = LibrarySearchController(preferences:preferences)
        XCTAssertEqual(first.sort,.modified)
        first.sort = .created
        XCTAssertEqual(LibrarySearchController(preferences:preferences).sort,.created)
        first.sort = .alphabetical
        XCTAssertEqual(LibrarySearchController(preferences:preferences).sort,.alphabetical)
        preferences.set(Data("invalid".utf8),forKey:LibrarySearchController.storageKey)
        XCTAssertEqual(LibrarySearchController(preferences:preferences).sort,.modified)
    }
    func testLatestQueryWinsAndStaleResultsAreCleared() async throws {
        let search = LibrarySearchController(preferences:MemoryAppearancePreferences())
        let docs = [document("First",text:"old"),document("Second",text:"new")]
        search.request(documents:docs,folders:[],query:"old",location:.all,debounce:.milliseconds(200))
        search.request(documents:docs,folders:[],query:"new",location:.all,debounce:.zero)
        XCTAssertTrue(search.isSearching)
        XCTAssertTrue(search.result.documents.isEmpty)
        try await wait(search)
        XCTAssertEqual(search.result.documents.map(\.id),[docs[1].id])
        try await Task.sleep(for:.milliseconds(250))
        XCTAssertEqual(search.result.documents.map(\.id),[docs[1].id])
        search.request(documents:docs,folders:[],query:"missing",location:.all)
        XCTAssertTrue(search.result.documents.isEmpty)
        search.cancel()
        try await Task.sleep(for:.milliseconds(150))
        XCTAssertFalse(search.isSearching)
        XCTAssertTrue(search.result.documents.isEmpty)
    }
    func testNestedFoldersRoundTripAndCannotDeleteParentWithChildren() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let repository = LibraryRepository(directory:dir)
        var archive = try repository.createFolder(named:"Parent")
        let parent = try XCTUnwrap(archive.folders.first)
        archive = try repository.createFolder(named:"Child",in:parent.id)
        let child = try XCTUnwrap(archive.folders.first(where:{$0.parentID == parent.id}))
        archive = try repository.createDocument(in:child.id)
        let id = archive.activeDocumentID
        XCTAssertEqual(try repository.load().folders.first(where:{$0.id == child.id})?.parentID,parent.id)
        XCTAssertThrowsError(try repository.deleteFolder(confirmed:parent))
        XCTAssertNotNil(try repository.load().documents.first(where:{$0.id == id}))
        let session = LibrarySession(repository:repository)
        XCTAssertNotNil(session.requestFolderDeletion(parent.id))
        session.cancelDeletion()
        XCTAssertThrowsError(try repository.createFolder(named:"Bad",in:UUID()))
    }
    func testOldFolderDataWithoutParentLoadsAndMalformedTreeDoesNotRewriteArchive() throws {
        let old = Data(#"{"id":"00000000-0000-0000-0000-000000000001","name":"Old","createdAt":0}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(LibraryFolder.self,from:old).parentID)
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let repository = LibraryRepository(directory:dir)
        var archive = try repository.createFolder(named:"Cycle")
        archive.folders[0].parentID = archive.folders[0].id
        let data = try JSONEncoder().encode(archive)
        try data.write(to:repository.fileURL)
        XCTAssertThrowsError(try repository.load())
        XCTAssertTrue(try Data(contentsOf:repository.fileURL) == data)
    }
    func testSearchDoesNotRewriteDocumentsAndOpensCorrectDuplicateTitle() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let repository = LibraryRepository(directory:dir)
        let library = LibrarySession(repository:repository)
        let first = try XCTUnwrap(library.activeDocumentID)
        library.draft.buffer.text = "First content"
        XCTAssertTrue(library.renameDocument(first,to:"Same title"))
        XCTAssertTrue(library.createDocument())
        let second = try XCTUnwrap(library.activeDocumentID)
        library.draft.buffer.text = "Hidden UNIQUE NEEDLE 🌹"
        library.draft.buffer.letterAppearance = LetterAppearance(paperStyle:.burgundy,inkColor:.gold,frameStyle:.victorian)
        XCTAssertTrue(library.renameDocument(second,to:"Same title"))
        let original = try Data(contentsOf:repository.fileURL)
        let docs = try repository.load().documents
        let search = LibrarySearchController(preferences:MemoryAppearancePreferences())
        search.request(documents:docs,folders:[],query:"unique needle",location:.all,debounce:.zero)
        try await wait(search)
        XCTAssertEqual(search.result.documents.map(\.id),[second])
        XCTAssertTrue(try Data(contentsOf:repository.fileURL) == original)
        XCTAssertEqual(search.result.documents[0].draft.letterAppearance,docs.first(where:{$0.id == second})?.draft.letterAppearance)
        XCTAssertTrue(library.openDocument(first))
        XCTAssertTrue(library.openDocument(search.result.documents[0].id))
        XCTAssertEqual(library.draft.buffer.text,"Hidden UNIQUE NEEDLE 🌹")
        XCTAssertEqual(library.draft.buffer.letterAppearance?.frameStyle,.victorian)
    }
    func testPanelSearchBindingAndArchiveUpdatesKeepSearchFocus() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let library = LibrarySession(repository:LibraryRepository(directory:dir))
        library.draft.buffer.text = "needle in content"
        XCTAssertTrue(library.draft.flush())
        let controller = LibrarySearchController(preferences:MemoryAppearancePreferences())
        _ = NSApplication.shared
        let host = NSHostingView(rootView:LibraryPanelView(library:library,searchController:controller,close:{}).environment(\.platenTheme,.gothicRomance).frame(width:430,height:620))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:430,height:620),styleMask:[.titled],backing:.buffered,defer:false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(150))
        let field = try XCTUnwrap(window.firstResponder as? NSTextView)
        XCTAssertFalse(field is WritingTextView)
        field.insertText("NEEDLE",replacementRange:NSRange(location:NSNotFound,length:0))
        try await Task.sleep(for:.milliseconds(180))
        try await wait(controller)
        XCTAssertEqual(controller.result.documents.count,1)
        XCTAssertTrue(window.firstResponder === field)
        XCTAssertTrue(library.createDocument())
        library.draft.buffer.text = "another needle"
        XCTAssertTrue(library.draft.flush())
        try await Task.sleep(for:.milliseconds(200))
        try await wait(controller)
        XCTAssertEqual(controller.result.documents.count,2)
        XCTAssertEqual(field.string,"NEEDLE")
        controller.sort = .alphabetical
        try await Task.sleep(for:.milliseconds(160))
        try await wait(controller)
        XCTAssertTrue(window.firstResponder === field)
    }
    func testLargeSearchRunsAsynchronouslyAndCancellationCompletes() async throws {
        let docs = (0..<4000).map { document("Document \($0)",text:String(repeating:"Русский English ",count:40)+" needle") }
        let search = LibrarySearchController(preferences:MemoryAppearancePreferences())
        search.request(documents:docs,folders:[],query:"needle",location:.all,debounce:.zero)
        XCTAssertTrue(search.isSearching)
        try await wait(search)
        XCTAssertEqual(search.result.documents.count,4000)
        let task = Task { try LibrarySearchEngine.search(documents:docs,folders:[],query:"missing",location:.all,sort:.modified) }
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancellation should propagate") } catch is CancellationError { } catch { XCTFail("Unexpected error") }
    }
}
