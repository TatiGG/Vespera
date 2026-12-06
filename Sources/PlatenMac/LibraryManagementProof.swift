import SwiftUI

@MainActor enum LibraryManagementProof {
    static func views() -> ([(String,AnyView)],[URL]) {
        var views: [(String,AnyView)] = [], directories: [URL] = []
        for theme in Theme.allCases {
            for small in [false,true] {
                for trash in [false,true] {
                    let directory = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("work/library-management-proof-\(UUID().uuidString)")
                    directories.append(directory)
                    let library = LibrarySession(repository:LibraryRepository(directory:directory))
                    let first = library.activeDocumentID!
                    library.draft.buffer.text = "Вечернее письмо. A quiet evening."
                    guard library.renameDocument(first,to:"Вечернее письмо"), library.setFavorite(first,enabled:true), library.createFolder(named:"Личные"), let parent = library.folders.first,
                          library.createFolder(named:"Письма",in:parent.id), let child = library.folders.first(where:{$0.parentID == parent.id}), library.createDocument(in:child.id) else { fatalError("Management fixture failed") }
                    let second = library.activeDocumentID!
                    library.draft.buffer.text = "Русский и English. Оформление останется в корзине."
                    library.draft.buffer.letterAppearance = LetterAppearance(paperStyle:.parchment,inkColor:.wine,frameStyle:.roses)
                    guard library.renameDocument(second,to:"Письмо в рамке"), library.setFavorite(second,enabled:true), library.createDocument(), let note = library.activeDocumentID else { fatalError("Management fixture failed") }
                    library.draft.buffer.text = "Старая записка, которую можно восстановить."
                    guard library.renameDocument(note,to:"Записка"), let deletion = library.requestDocumentDeletion(note), library.confirmDeletion(deletion.id) else { fatalError("Trash fixture failed") }
                    if trash {
                        guard let deletion = library.requestFolderDeletion(parent.id), library.confirmDeletion(deletion.id) else { fatalError("Folder trash fixture failed") }
                    }
                    let appearance = ThemeStore(defaults:MemoryAppearancePreferences())
                    appearance.theme = theme
                    let search = LibrarySearchController(preferences:MemoryAppearancePreferences())
                    views.append(("management-\(trash ? "trash" : "favorites")-\(theme.rawValue)\(small ? "-small" : "")",AnyView(EditorView(previewLight:true,appearance:appearance,buffer:library.draft.buffer,draftSession:library.draft,library:library,previewLibrary:true,libraryLocation:trash ? .trash : .favorites,librarySearch:search))))
                }
            }
        }
        return (views,directories)
    }
}
