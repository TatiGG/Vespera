import AppKit
import SwiftUI
import CryptoKit

enum BackupError: LocalizedError {
    case invalid, tooLarge, saveFailed, protectedDestination
    var errorDescription: String? {
        switch self {
        case .invalid: return "Архив повреждён, содержит неподдерживаемые данные или не прошёл проверку целостности. Библиотека не заменена."
        case .tooLarge: return "Архив превышает допустимые 256 МБ. Библиотека не заменена."
        case .saveFailed: return "Не удалось сохранить текущее письмо. Восстановление отменено."
        case .protectedDestination: return "Выберите файл за пределами внутренней папки библиотеки."
        }
    }
}

struct BackupSettings: Codable, Equatable {
    static let dataKeys = [ThemeStore.storageKey, ThemeStore.decorationStorageKey, AtmosphereSettings.storageKey, TypewriterSoundController.storageKey, LibrarySearchController.storageKey, LanguageStore.storageKey, CarriagePreferences.storageKey]
    static let boolKeys = ["nightlight", "showMachine"]
    var data: [String: Data]
    var flags: [String: Bool]
    static func capture(_ preferences: AppearancePreferences) -> Self {
        Self(data: Dictionary(uniqueKeysWithValues: dataKeys.compactMap { key in preferences.data(forKey:key).map { (key,$0) } }), flags: Dictionary(uniqueKeysWithValues: boolKeys.map { ($0, preferences.object(forKey:$0) as? Bool ?? true) }))
    }
    func validate() throws {
        guard Set(data.keys).isSubset(of:Set(Self.dataKeys)), Set(flags.keys) == Set(Self.boolKeys) else { throw BackupError.invalid }
        let decoder = JSONDecoder()
        for (key,value) in data {
            switch key {
            case LanguageStore.storageKey: _ = try decoder.decode(AppLanguage.self,from:value)
            case CarriagePreferences.storageKey: _ = try decoder.decode(CarriagePreferences.self,from:value)
            case ThemeStore.storageKey: _ = try decoder.decode(ThemeStore.Saved.self,from:value)
            case ThemeStore.decorationStorageKey: _ = try decoder.decode(DecorationPreferences.self,from:value)
            case AtmosphereSettings.storageKey: _ = try decoder.decode(AtmosphereSettings.self,from:value)
            case TypewriterSoundController.storageKey: _ = try decoder.decode(TypewriterSoundSettings.self,from:value)
            case LibrarySearchController.storageKey: _ = try decoder.decode(LibrarySortOrder.self,from:value)
            default: throw BackupError.invalid
            }
        }
    }
    func apply(to preferences: AppearancePreferences) {
        for key in Self.dataKeys { preferences.set(data[key],forKey:key) }
        for key in Self.boolKeys { preferences.set(flags[key],forKey:key) }
    }
}

struct LibraryBackup: Codable {
    var createdAt: Date
    var library: LibraryArchive
    var settings: BackupSettings
    private struct Envelope: Codable { var version: Int; var payload: Data; var sha256: String }
    static let maximumSize = 256 * 1024 * 1024
    private static func digest(_ data: Data) -> String { SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined() }
    func encoded(repository: LibraryRepository) throws -> Data {
        try repository.validate(library); try settings.validate()
        let payload = try JSONEncoder().encode(self)
        let data = try JSONEncoder().encode(Envelope(version:1,payload:payload,sha256:Self.digest(payload)))
        guard data.count <= Self.maximumSize else { throw BackupError.tooLarge }
        return data
    }
    static func decode(_ data: Data, repository: LibraryRepository) throws -> Self {
        guard data.count <= maximumSize else { throw BackupError.tooLarge }
        do {
            let envelope = try JSONDecoder().decode(Envelope.self,from:data)
            guard envelope.version == 1, envelope.sha256 == digest(envelope.payload) else { throw BackupError.invalid }
            let backup = try JSONDecoder().decode(Self.self,from:envelope.payload)
            guard backup.createdAt.timeIntervalSince1970.isFinite else { throw BackupError.invalid }
            try repository.validate(backup.library); try backup.settings.validate()
            return backup
        } catch { throw BackupError.invalid }
    }
    static func read(_ url: URL, repository: LibraryRepository) throws -> Self {
        let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard size <= maximumSize else { throw BackupError.tooLarge }
        return try decode(Data(contentsOf:url),repository:repository)
    }
    static func checkDestination(_ url: URL, repository: LibraryRepository) throws {
        let directory = try repository.fileURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path + "/"
        // Foundation may leave a nonexistent leaf unresolved, so resolve its existing parent too.
        let candidates = [url.resolvingSymlinksInPath().standardizedFileURL,
                          url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent).standardizedFileURL]
        guard candidates.allSatisfy({ !$0.path.hasPrefix(directory) && $0.path + "/" != directory }) else { throw BackupError.protectedDestination }
    }
}

@MainActor final class LibraryBackupController: ObservableObject {
    struct Pending: Identifiable {
        let id = UUID()
        let backup: LibraryBackup
        let revision: Int
    }
    @Published var pending: Pending?
    @Published var message: String?
    @Published private(set) var busy = false
    private let preferences: AppearancePreferences
    init(preferences: AppearancePreferences = UserDefaults.standard) { self.preferences = preferences }
    private func snapshot(_ library: LibrarySession) throws -> LibraryBackup {
        guard library.refresh(), let archive = library.archive else { throw BackupError.saveFailed }
        return LibraryBackup(createdAt:Date(),library:archive,settings:.capture(preferences))
    }
    func save(_ library: LibrarySession) async {
        let panel = NSSavePanel()
        panel.title = Localizer.current("Резервная копия библиотеки")
        panel.nameFieldStringValue = "Vespera-\(Date().formatted(.iso8601.year().month().day().dateSeparator(.dash))).platenbackup"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true; defer { busy = false }
        do {
            try LibraryBackup.checkDestination(url,repository:library.repository)
            let backup = try snapshot(library), repository = library.repository
            try await Task.detached {
                let data = try backup.encoded(repository:repository)
                try data.write(to:url,options:.atomic)
            }.value
            message = "Резервная копия сохранена: \(url.lastPathComponent)"
        } catch { message = "Не удалось создать копию: \(error.localizedDescription)" }
    }
    func chooseRestore(_ library: LibrarySession) async {
        let panel = NSOpenPanel()
        panel.title = Localizer.current("Восстановить библиотеку")
        panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true; defer { busy = false }
        do {
            // Read/hash/decode off the UI thread. No application data changes here.
            let repository = library.repository
            let backup = try await Task.detached { try LibraryBackup.read(url,repository:repository) }.value
            let current = try snapshot(library)
            pending = Pending(backup:backup,revision:current.library.revision)
        } catch { message = error.localizedDescription }
    }
    func confirm(_ library: LibrarySession, request: Pending? = nil, appearance: ThemeStore, sound: TypewriterSoundController?) {
        guard let request = request ?? pending else { return }
        pending = nil; busy = true; defer { busy = false }
        do {
            let recovery = try snapshot(library).encoded(repository:library.repository)
            let recoveryURL = try library.restoreBackup(request.backup.library,expectedRevision:request.revision,recovery:recovery)
            request.backup.settings.apply(to:preferences)
            appearance.reloadPreferences()
            LanguageStore.shared.reload()
            let settings = preferences.data(forKey:TypewriterSoundController.storageKey).flatMap { try? JSONDecoder().decode(TypewriterSoundSettings.self,from:$0) } ?? TypewriterSoundSettings()
            sound?.update(settings)
            // The editor is rebuilt after restoring, so keep the notification outside its lifetime.
            let alert = NSAlert()
            alert.messageText = Localizer.current("Библиотека восстановлена")
            alert.informativeText = Localizer.current("Страховочная копия прежней библиотеки: \(recoveryURL.path)")
            alert.runModal()
        } catch { message = "Восстановление отменено: \(error.localizedDescription)" }
    }
}

struct LibraryBackupControls: View {
    @Environment(\.vesperaLanguage) private var language
    @ObservedObject var library: LibrarySession
    @ObservedObject var appearance: ThemeStore
    var sound: TypewriterSoundController?
    @StateObject private var controller = LibraryBackupController()
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            VText("Все письма, папки, корзина, оформление и настройки приложения.").font(.system(size:11,design:.monospaced)).fixedSize(horizontal:false,vertical:true)
            Button(v:"Создать резервную копию…") { Task { await controller.save(library) } }
            Button(v:"Восстановить из копии…") { Task { await controller.chooseRestore(library) } }
            if let message = controller.message { VText(value:message).font(.system(size:11,design:.monospaced)).textSelection(.enabled).fixedSize(horizontal:false,vertical:true) }
        }.font(.system(size:12,design:.monospaced)).padding(.vertical,8)
            .disabled(controller.busy || !library.canManage)
            .alert(item:$controller.pending) { request in
                Alert(title:Text(Localizer.text("Заменить текущую библиотеку?",language:language)),message:Text(Localizer.text("Из копии будут восстановлены \(request.backup.library.documents.count) писем, \(request.backup.library.folders.count) папок и настройки. Текущая библиотека будет заменена целиком. Перед заменой сохранится страховочная копия. При изменении библиотеки подтверждение потребуется повторить.",language:language)),primaryButton:.destructive(Text(Localizer.text("Заменить и восстановить",language:language))) { controller.confirm(library,request:request,appearance:appearance,sound:sound) },secondaryButton:.cancel(Text(Localizer.text("Отмена",language:language))))
            }
    }
}
