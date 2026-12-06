import SwiftUI

private struct LibraryNamePrompt: Identifiable {
    enum Action { case createFolder(UUID?), renameDocument(UUID), renameFolder(UUID) }
    let id = UUID()
    let title: String
    let initial: String
    let action: Action
}

struct LibraryPanelView: View {
    @ObservedObject var library: LibrarySession
    let close: () -> Void
    @Environment(\.vesperaLanguage) private var language
    @Environment(\.platenTheme) private var theme
    @State private var location: LibraryLocation = .all
    @State private var query = ""
    @State private var namePrompt: LibraryNamePrompt?
    @State private var deletionPrompt: LibraryDeletionRequest?
    @FocusState private var searchFocused: Bool
    @StateObject private var search: LibrarySearchController
    init(library: LibrarySession, initialQuery: String = "", initialLocation: LibraryLocation = .all, searchController: LibrarySearchController? = nil, close: @escaping () -> Void) {
        self.library = library; self.close = close
        _query = State(initialValue: initialQuery)
        _location = State(initialValue: initialLocation)
        _search = StateObject(wrappedValue: searchController ?? LibrarySearchController())
    }
    private var documents: [LibraryDocument] { search.result.documents }
    private func updateSearch() {
        search.request(documents:library.archive?.documents ?? [],folders:library.archive?.folders ?? [],query:query,location:location,trash:library.archive?.trashItems ?? [])
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                VText("Ящик").font(.system(size: 20, design: .monospaced))
                Spacer()
                Button(action: close) { Image(systemName: "xmark").frame(width: 28, height: 28) }.buttonStyle(.plain).vAccessibilityLabel("Закрыть Ящик").vHelp("Закрыть Ящик (Escape)")
            }
            HStack(spacing: 18) {
                Button { if library.createDocument(in: location.folderID) { close() } } label: { Label(v:"Новый лист", systemImage: "square.and.pencil") }
                Button { prompt("Новая папка", initial: "", action: .createFolder(location.folderID)) } label: { Label(v:"Папка", systemImage: "folder.badge.plus") }
            }.buttonStyle(.plain).disabled(!library.canManage || location == .trash)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(theme.palette.bronze)
                TextField(v:"Название или текст…", text: $query).textFieldStyle(.plain).focused($searchFocused)
            }
            StudioPicker("Сортировка",selection:$search.sort,options:LibrarySortOrder.allCases,title:{$0.title})
            separator
            if let error = library.errorMessage {
                VStack(alignment: .leading, spacing: 8) {
                    VText(value:error).foregroundStyle(theme == .gothicRomance ? Color(hex: 0xEE8893) : theme.palette.panelText)
                    HStack {
                        Button(v:"Обновить Ящик") { library.refresh() }
                        Button(v:"Скрыть") { library.clearError() }
                    }.buttonStyle(.plain)
                }.font(.system(size: 11, design: .monospaced))
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    heading("ПАПКИ")
                    locationRow("Все письма", symbol: "tray", value: .all, count: search.result.totalCount)
                    locationRow("Без папки", symbol: "doc.text", value: .root, count: search.result.rootCount)
                    locationRow("Избранное", symbol: "star", value: .favorites, count: search.result.favoriteCount)
                    locationRow("Корзина", symbol: "trash", value: .trash, count: search.result.trashCount)
                    ForEach(search.result.folders) { row in
                        let folder = row.folder
                        HStack(spacing: 4) {
                            locationRow(folder.name, symbol: "folder", value: .folder(folder.id), count: search.result.folderCounts[folder.id, default:0]).padding(.leading, CGFloat(min(6,row.depth))*10)
                            Menu {
                                Button(v:"Переименовать") { prompt("Название папки", initial: folder.name, action: .renameFolder(folder.id)) }
                                Button(v:"В корзину…", role: .destructive) { deletionPrompt = library.requestFolderDeletion(folder.id) }
                            } label: { Image(systemName: "ellipsis").frame(width: 24, height: 24) }.menuStyle(.borderlessButton).fixedSize().vHelp("Действия с папкой \(folder.name)")
                        }
                    }
                    separator.padding(.vertical, 12)
                    heading(search.isSearching ? "ПОИСК…" : "НАЙДЕНО: \(location == .trash ? search.result.trashEntries.count : documents.count)")
                    if case .folder = location { VText("Включая вложенные папки").font(.system(size:9,design:.monospaced)).foregroundStyle(theme.palette.panelText.opacity(0.65)) }
                    if location == .trash {
                        ForEach(search.result.trashEntries) { item in trashRow(item) }
                    }
                    ForEach(location == .trash ? [] : documents) { document in
                        HStack(alignment: .top, spacing: 8) {
                            Button {
                                if library.openDocument(document.id) { close() }
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 6) {
                                        if document.id == library.activeDocumentID { Image(systemName: "circle.fill").font(.system(size: 5)) }
                                        if document.isFavorite { Image(systemName: "star.fill").font(.system(size:9)) }
                                        Text(document.title).font(.system(size: 14, design: .monospaced)).lineLimit(2).multilineTextAlignment(.leading)
                                    }
                                    VText("\(document.draft.modifiedAt.formatted(Date.FormatStyle(date:.abbreviated,time:.shortened).locale(Locale(identifier:language.rawValue)))) · \(search.result.characterCounts[document.id, default:0]) знаков")
                                        .font(.system(size: 9, design: .monospaced)).foregroundStyle(theme.palette.panelText.opacity(0.70))
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10).padding(.horizontal, 8).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Menu { documentActions(document) } label: { Image(systemName: "ellipsis").frame(width: 24, height: 28) }.menuStyle(.borderlessButton).fixedSize().padding(.top, 6).vHelp("Действия с письмом \(document.title)")
                        }.background(document.id == library.activeDocumentID ? theme.palette.bronze.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 4))
                            .contextMenu { documentActions(document) }
                        separator
                    }
                    if (location == .trash ? search.result.trashEntries.isEmpty : documents.isEmpty) && !search.isSearching {
                        VStack(alignment: .leading, spacing: 8) {
                            let emptyQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            VText(value:emptyQuery ? (location == .trash ? "Корзина пуста" : location == .favorites ? "В избранном пока нет писем" : "Здесь пока нет писем") : "Письма не найдены")
                            VText(value:emptyQuery ? (location == .trash ? "Удалённые письма и папки появятся здесь." : location == .favorites ? "Добавьте письмо через меню «…»." : "Создайте новый лист или выберите другую папку.") : "Попробуйте другое слово или выберите «Все письма».")
                                .font(.system(size: 10, design: .monospaced))
                            if !emptyQuery { Button(v:"Сбросить поиск") { query = "" }.buttonStyle(.plain) }
                        }.foregroundStyle(theme.palette.panelText.opacity(0.7)).padding(.vertical, 20)
                    }
                }.padding(.bottom, 24).padding(.trailing, 18)
            }
        }.font(.system(size: 12, design: .monospaced)).foregroundStyle(theme.palette.panelText)
            .padding(.horizontal, 24).padding(.top, 22).background(PaperSurface(light: true))
            .tint(theme == .classic ? Color(hex: 0x657B51) : theme.palette.accent)
            .onAppear { searchFocused = true; updateSearch() }
            .onChange(of: query) { _ in updateSearch() }
            .onChange(of: location) { _ in updateSearch() }
            .onChange(of: search.sort) { _ in updateSearch() }
            .onChange(of: library.archive?.revision) { _ in updateSearch() }
            .onDisappear { search.cancel() }
            .onExitCommand(perform: close)
            .sheet(item: $namePrompt) { prompt in
                LibraryNameSheet(library: library, prompt: prompt) { namePrompt = nil }
            }
            .alert(item: $deletionPrompt) { request in
                Alert(title: Text(Localizer.text(request.title,language:language)), message: Text(Localizer.text(request.message,language:language)), primaryButton: .destructive(Text(Localizer.text(request.confirmLabel,language:language))) { library.confirmDeletion(request.id) }, secondaryButton: .cancel(Text(Localizer.text("Отмена",language:language))) { library.cancelDeletion() })
            }
            .onChange(of: library.archive?.folders.map(\.id) ?? []) { ids in
                if case .folder(let id) = location, !ids.contains(id) { location = .all }
            }
    }
    private var separator: some View { Rectangle().fill(theme.palette.bronze.opacity(0.28)).frame(height: 0.5) }
    private func heading(_ text: String) -> some View { VText(value:text).font(.system(size: 9, design: .monospaced)).tracking(2).foregroundStyle(theme.palette.panelText.opacity(0.7)).padding(.bottom, 6) }
    private func locationRow(_ title: String, symbol: String, value: LibraryLocation, count: Int) -> some View {
        Button { location = value } label: {
            HStack {
                Group {
                    if case .folder = value { Label(title,systemImage:symbol) }
                    else { Label(value:title,systemImage:symbol) }
                }.lineLimit(1)
                Spacer()
                VText("\(count)").foregroundStyle(theme.palette.panelText.opacity(0.6))
            }.padding(.vertical, 8).padding(.horizontal, 8).contentShape(Rectangle())
        }.buttonStyle(.plain).background(location == value ? theme.palette.bronze.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 4))
    }
    @ViewBuilder private func documentActions(_ document: LibraryDocument) -> some View {
        Button(value:document.isFavorite ? "Убрать из избранного" : "В избранное") { library.setFavorite(document.id, enabled: !document.isFavorite) }
        Button(v:"Открыть") { if library.openDocument(document.id) { close() } }
        Button(v:"Переименовать") { prompt("Название письма", initial: document.title, action: .renameDocument(document.id)) }
        Menu(v:"Переместить") {
            Button(v:"Без папки") { library.moveDocument(document.id, to: nil) }.disabled(document.folderID == nil)
            ForEach(library.folders) { folder in
                Button(folder.name) { library.moveDocument(document.id, to: folder.id) }.disabled(document.folderID == folder.id)
            }
        }
        Divider()
        Button(v:"В корзину…", role: .destructive) { deletionPrompt = library.requestDocumentDeletion(document.id) }
    }
    private func trashRow(_ item: LibraryTrashEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(item.title, systemImage: item.isFolder ? "folder" : "doc.text").font(.system(size:14,design:.monospaced))
            VText("Писем: \(item.documents.count) · \(item.deletedAt.formatted(Date.FormatStyle(date:.abbreviated,time:.shortened).locale(Locale(identifier:language.rawValue))))").font(.system(size:9,design:.monospaced)).foregroundStyle(theme.palette.panelText.opacity(0.7))
            HStack {
                Button(v:"Восстановить") { library.restoreTrash(item.id) }
                Spacer()
                Menu { Button(v:"Удалить навсегда…", role:.destructive) { deletionPrompt = library.requestPermanentDeletion(item.id) } } label: { Image(systemName:"ellipsis") }.menuStyle(.borderlessButton).fixedSize()
            }.buttonStyle(.plain)
            separator
        }.padding(.vertical,8)
    }
    private func prompt(_ title: String, initial: String, action: LibraryNamePrompt.Action) {
        library.clearError()
        namePrompt = LibraryNamePrompt(title: title, initial: initial, action: action)
    }
}

private struct LibraryNameSheet: View {
    @ObservedObject var library: LibrarySession
    let prompt: LibraryNamePrompt
    let close: () -> Void
    @State private var name: String
    @State private var submitting = false
    @FocusState private var focused: Bool
    @Environment(\.platenTheme) private var theme
    init(library: LibrarySession, prompt: LibraryNamePrompt, close: @escaping () -> Void) {
        self.library = library; self.prompt = prompt; self.close = close
        _name = State(initialValue: prompt.initial)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VText(value:prompt.title).font(.system(size: 17, design: .monospaced))
            TextField(v:"Название", text: $name).textFieldStyle(.roundedBorder).focused($focused).onSubmit(save)
            if let error = library.errorMessage { VText(value:error).font(.system(size: 11, design: .monospaced)).foregroundStyle(theme == .gothicRomance ? Color(hex: 0xEE8893) : theme.palette.panelText) }
            HStack {
                Spacer()
                Button(v:"Отмена") { library.clearError(); close() }.keyboardShortcut(.cancelAction)
                Button(v:"Сохранить", action: save).keyboardShortcut(.defaultAction).disabled(submitting)
            }
        }.font(.system(size: 12, design: .monospaced)).padding(24).frame(width: 390)
            .foregroundStyle(theme.palette.panelText).background(PaperSurface(light: true)).onAppear { focused = true }
    }
    private func save() {
        guard !submitting else { return }
        submitting = true
        let success: Bool
        switch prompt.action {
        case .createFolder(let parent): success = library.createFolder(named: name, in: parent)
        case .renameDocument(let id): success = library.renameDocument(id, to: name)
        case .renameFolder(let id): success = library.renameFolder(id, to: name)
        }
        if success { close() } else { submitting = false }
    }
}
