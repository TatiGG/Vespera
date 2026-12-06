import Foundation
import Combine

enum LibraryLocation: Equatable { case all, root, favorites, trash, folder(UUID)
    var folderID: UUID? { if case .folder(let id) = self { return id }; return nil }
}
enum LibrarySortOrder: String, Codable, CaseIterable, Identifiable {
    case modified, created, alphabetical
    var id: Self { self }
    var title: String { switch self { case .modified: return "Изменены недавно"; case .created: return "Созданы недавно"; case .alphabetical: return "По алфавиту" } }
}
struct LibraryFolderRow: Identifiable {
    let folder: LibraryFolder
    let depth: Int
    var id: UUID { folder.id }
}
struct LibrarySearchResult {
    var documents: [LibraryDocument] = []
    var folders: [LibraryFolderRow] = []
    var folderCounts: [UUID:Int] = [:]
    var characterCounts: [UUID:Int] = [:]
    var totalCount = 0
    var rootCount = 0
    var favoriteCount = 0
    var trashCount = 0
    var trashEntries: [LibraryTrashEntry] = []
}
struct LibraryFolderTree {
    private let children: [UUID:[LibraryFolder]]
    let rows: [LibraryFolderRow]
    init(folders: [LibraryFolder]) {
        let ids = Set(folders.map(\.id))
        let grouped = Dictionary(grouping:folders.compactMap { folder in folder.parentID.map { ($0,folder) } },by: { $0.0 }).mapValues { $0.map(\.1) }
        children = grouped
        func ordered(_ folders: [LibraryFolder]) -> [LibraryFolder] {
            folders.sorted { a,b in
                let order = a.name.localizedStandardCompare(b.name)
                return order == .orderedSame ? a.id.uuidString < b.id.uuidString : order == .orderedAscending
            }
        }
        var stack = ordered(folders.filter { $0.parentID == nil || !ids.contains($0.parentID!) }).reversed().map { ($0,0) }
        var result: [LibraryFolderRow] = [], visited = Set<UUID>()
        while let (folder,depth) = stack.popLast() {
            guard visited.insert(folder.id).inserted else { continue }
            result.append(LibraryFolderRow(folder:folder,depth:depth))
            stack += ordered(grouped[folder.id] ?? []).reversed().map { ($0,depth+1) }
        }
        rows = result
    }
    func descendants(including id: UUID) -> Set<UUID> {
        var stack = [id], result = Set<UUID>()
        while let id = stack.popLast() {
            guard result.insert(id).inserted else { continue }
            stack += (children[id] ?? []).map(\.id)
        }
        return result
    }
}
enum LibrarySearchEngine {
    static func search(documents: [LibraryDocument], folders: [LibraryFolder], query: String, location: LibraryLocation, sort: LibrarySortOrder, trash: [LibraryTrashEntry] = []) throws -> LibrarySearchResult {
        try Task.checkCancellation()
        let tree = LibraryFolderTree(folders:folders)
        let descendants = location.folderID.map { tree.descendants(including:$0) }
        let query = query.trimmingCharacters(in:.whitespacesAndNewlines)
        func matches(_ value: String) -> Bool {
            value.range(of:query,options:[.caseInsensitive,.diacriticInsensitive],locale:.current) != nil
        }
        var result = LibrarySearchResult(folders:tree.rows,totalCount:documents.count)
        result.favoriteCount = documents.filter(\.isFavorite).count
        result.trashCount = trash.count
        for document in documents {
            if let id = document.folderID { result.folderCounts[id,default:0] += 1 } else { result.rootCount += 1 }
        }
        let candidates = location == .trash ? trash.flatMap(\.documents) : documents
        for document in candidates {
            try Task.checkCancellation()
            let inScope: Bool
            switch location {
            case .all, .trash: inScope = true
            case .favorites: inScope = document.isFavorite
            case .root: inScope = document.folderID == nil
            case .folder: inScope = document.folderID.map { descendants?.contains($0) == true } ?? false
            }
            if inScope && (query.isEmpty || matches(document.title) || matches(document.draft.text)) {
                result.documents.append(document)
                result.characterCounts[document.id] = document.characterCount
            }
        }
        if location == .trash {
            let found = Set(result.documents.map(\.id))
            result.trashEntries = trash.filter { entry in
                query.isEmpty || entry.documents.contains(where:{found.contains($0.id)}) || entry.folders.contains(where:{matches($0.name)})
            }.sorted { a,b in
                if sort == .alphabetical {
                    let title = a.title.localizedStandardCompare(b.title)
                    if title != .orderedSame { return title == .orderedAscending }
                } else {
                    let aDate = sort == .created ? (a.folders.first(where:{$0.id == a.rootFolderID})?.createdAt ?? a.documents.first?.draft.createdAt ?? a.deletedAt) : a.deletedAt
                    let bDate = sort == .created ? (b.folders.first(where:{$0.id == b.rootFolderID})?.createdAt ?? b.documents.first?.draft.createdAt ?? b.deletedAt) : b.deletedAt
                    if aDate != bDate { return aDate > bDate }
                }
                return a.id.uuidString < b.id.uuidString
            }
        }
        for row in tree.rows.reversed() {
            if let parent = row.folder.parentID { result.folderCounts[parent,default:0] += result.folderCounts[row.id,default:0] }
        }
        var comparisons = 0
        result.documents = try result.documents.sorted { a,b in
            comparisons += 1
            if comparisons.isMultiple(of:128) { try Task.checkCancellation() }
            switch sort {
            case .created where a.draft.createdAt != b.draft.createdAt: return a.draft.createdAt > b.draft.createdAt
            case .modified where a.draft.modifiedAt != b.draft.modifiedAt: return a.draft.modifiedAt > b.draft.modifiedAt
            default: break
            }
            let title = a.title.localizedStandardCompare(b.title)
            return title == .orderedSame ? a.id.uuidString < b.id.uuidString : title == .orderedAscending
        }
        try Task.checkCancellation()
        return result
    }
}
private actor LibrarySearchWorker {
    func search(documents: [LibraryDocument], folders: [LibraryFolder], query: String, location: LibraryLocation, sort: LibrarySortOrder, trash: [LibraryTrashEntry] = []) throws -> LibrarySearchResult {
        try LibrarySearchEngine.search(documents:documents,folders:folders,query:query,location:location,sort:sort,trash:trash)
    }
}
@MainActor final class LibrarySearchController: ObservableObject {
    nonisolated static let storageKey = "PlatenMac.library-sort.v1"
    @Published var sort: LibrarySortOrder {
        didSet { if let data = try? JSONEncoder().encode(sort) { preferences.set(data,forKey:Self.storageKey) } }
    }
    @Published private(set) var result = LibrarySearchResult()
    @Published private(set) var isSearching = false
    private let preferences: AppearancePreferences
    private let worker = LibrarySearchWorker()
    private var task: Task<Void,Never>?
    private var generation = 0
    init(preferences: AppearancePreferences = UserDefaults.standard) {
        self.preferences = preferences
        sort = preferences.data(forKey:Self.storageKey).flatMap { try? JSONDecoder().decode(LibrarySortOrder.self,from:$0) } ?? .modified
    }
    func request(documents: [LibraryDocument], folders: [LibraryFolder], query: String, location: LibraryLocation, debounce: Duration = .milliseconds(120), trash: [LibraryTrashEntry] = []) {
        generation += 1
        let token = generation, sort = sort
        task?.cancel()
        isSearching = true
        result.trashEntries = []
        result.documents = [] // Stale results cannot be opened while a newer query is pending.
        task = Task { [weak self, worker] in
            do {
                if !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { try await Task.sleep(for:debounce) }
                let found = try await worker.search(documents:documents,folders:folders,query:query,location:location,sort:sort,trash:trash)
                guard let self, !Task.isCancelled, self.generation == token else { return }
                self.result = found
                self.isSearching = false
            } catch {
                guard let self, self.generation == token else { return }
                self.isSearching = false
            }
        }
    }
    func cancel() { generation += 1; task?.cancel(); task = nil; isSearching = false }
    deinit { task?.cancel() }
}
