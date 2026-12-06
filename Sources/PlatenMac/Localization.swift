import SwiftUI
import AppKit

enum AppLanguage: String, CaseIterable, Codable, Identifiable {
    case ru, en
    var id: String { rawValue }
    var title: String { self == .ru ? "Русский" : "English" }
    init(from decoder: Decoder) throws {
        self = Self(rawValue:(try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .ru
    }
}

struct VMessage: ExpressibleByStringLiteral, ExpressibleByStringInterpolation {
    let key: String
    let arguments: [String]
    init(stringLiteral value: String) { key = value; arguments = [] }
    init(stringInterpolation: StringInterpolation) { key = stringInterpolation.key; arguments = stringInterpolation.arguments }
    init(value: String) { key = value; arguments = [] }
    struct StringInterpolation: StringInterpolationProtocol {
        var key = "", arguments: [String] = []
        init(literalCapacity: Int, interpolationCount: Int) {}
        mutating func appendLiteral(_ literal: String) { key += literal }
        mutating func appendInterpolation<T>(_ value: T) { key += "{\(arguments.count)}"; arguments.append(String(describing:value)) }
    }
}

enum Localizer {
    private static let lock = NSLock()
    private static var active: AppLanguage = .ru
    static var activeLanguage: AppLanguage {
        get { lock.lock(); defer { lock.unlock() }; return active }
        set { lock.lock(); active = newValue; lock.unlock() }
    }
    static let english: [String:String] = {
        guard let url = AppResources.bundle.url(forResource:"English",withExtension:"json"), let data = try? Data(contentsOf:url),
              let values = try? JSONDecoder().decode([String:String].self,from:data) else { return [:] }
        return values.filter { !$0.value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
    }()
    private static let formats: [(String,NSRegularExpression,String)] = english.compactMap { key,value in
        guard key.contains("{0}") else { return nil }
        var pattern = NSRegularExpression.escapedPattern(for:key)
        for index in 0..<20 { pattern = pattern.replacingOccurrences(of:NSRegularExpression.escapedPattern(for:"{\(index)}"),with:"(.*?)") }
        guard let expression = try? NSRegularExpression(pattern:"^"+pattern+"$",options:.dotMatchesLineSeparators) else { return nil }
        return (key,expression,value)
    }.sorted { $0.0.count > $1.0.count }
    static func text(_ value: String, language: AppLanguage) -> String {
        guard language == .en else { return value }
        if let translated = english[value] { return translated }
        for (_,expression,translation) in formats {
            let source = value as NSString
            guard let match = expression.firstMatch(in:value,range:NSRange(location:0,length:source.length)) else { continue }
            let arguments = (1..<match.numberOfRanges).map { index -> String in
                let range = match.range(at:index)
                return range.location == NSNotFound ? "" : source.substring(with:range)
            }
            return render(translation,arguments:arguments)
        }
        return value // Safe source-language fallback; never display missing-key markers.
    }
    static func text(_ message: VMessage, language: AppLanguage) -> String {
        if message.arguments.isEmpty { return text(message.key,language:language) }
        let template = language == .en ? english[message.key] ?? message.key : message.key
        return render(template,arguments:message.arguments)
    }
    private static func render(_ template: String, arguments: [String]) -> String {
        // One pass: interpolated user names and text are opaque, even if they contain tokens.
        guard let expression = try? NSRegularExpression(pattern:#"\{([0-9]+)\}"#) else { return template }
        let source = template as NSString
        let result = NSMutableString(string:template)
        for match in expression.matches(in:template,range:NSRange(location:0,length:source.length)).reversed() {
            guard let index = Int(source.substring(with:match.range(at:1))), arguments.indices.contains(index) else { continue }
            result.replaceCharacters(in:match.range,with:arguments[index])
        }
        return result as String
    }
    static func current(_ value: String) -> String { text(value,language:activeLanguage) }
}

final class LanguageStore: ObservableObject {
    static let storageKey = "PlatenMac.language.v1"
    static let shared = LanguageStore(preferences:UserDefaults.standard,systemPresentation:true)
    private let preferences: AppearancePreferences
    private let systemPresentation: Bool
    @Published var language: AppLanguage {
        didSet {
            guard language != oldValue else { return }
            if let data = try? JSONEncoder().encode(language) { preferences.set(data,forKey:Self.storageKey) }
            if systemPresentation { Localizer.activeLanguage = language }
        }
    }
    init(preferences: AppearancePreferences = UserDefaults.standard, systemPresentation: Bool = false) {
        self.preferences = preferences; self.systemPresentation = systemPresentation
        language = preferences.data(forKey:Self.storageKey).flatMap { try? JSONDecoder().decode(AppLanguage.self,from:$0) } ?? .ru
        if systemPresentation { Localizer.activeLanguage = language }
    }
    func reload() {
        language = preferences.data(forKey:Self.storageKey).flatMap { try? JSONDecoder().decode(AppLanguage.self,from:$0) } ?? .ru
    }
}
private struct VLanguageKey: EnvironmentKey { static let defaultValue = AppLanguage.ru }
private struct VLanguageStoreKey: EnvironmentKey { static let defaultValue = LanguageStore.shared }
extension EnvironmentValues {
    var vesperaLanguage: AppLanguage { get { self[VLanguageKey.self] } set { self[VLanguageKey.self] = newValue } }
    var vesperaLanguageStore: LanguageStore { get { self[VLanguageStoreKey.self] } set { self[VLanguageStoreKey.self] = newValue } }
}
struct VText: View {
    let message: VMessage
    @Environment(\.vesperaLanguage) private var language
    init(_ message: VMessage) { self.message = message }
    init(value: String) { message = VMessage(value:value) }
    var body: some View { Text(verbatim:Localizer.text(message,language:language)) }
}
private struct VLocalizationRoot: ViewModifier {
    @ObservedObject var store: LanguageStore
    func body(content: Content) -> some View {
        content.environment(\.vesperaLanguage,store.language).environment(\.vesperaLanguageStore,store)
            .environment(\.locale,Locale(identifier:store.language.rawValue))
            .onChange(of:store.language) { _ in AppBrand.updateApplicationMenu(NSApp.mainMenu) }
    }
}
extension View {
    func vesperaLocalized(store: LanguageStore) -> some View { modifier(VLocalizationRoot(store:store)) }
    func vHelp(_ message: VMessage) -> some View { modifier(VAccessibility(message:message,kind:0)) }
    func vHelp(value: String) -> some View { vHelp(VMessage(value:value)) }
    func vAccessibilityLabel(_ message: VMessage) -> some View { modifier(VAccessibility(message:message,kind:1)) }
    func vAccessibilityLabel(value: String) -> some View { vAccessibilityLabel(VMessage(value:value)) }
    func vAccessibilityValue(_ message: VMessage) -> some View { modifier(VAccessibility(message:message,kind:2)) }
    func vAccessibilityValue(value: String) -> some View { vAccessibilityValue(VMessage(value:value)) }
}
private struct VAccessibility: ViewModifier {
    let message: VMessage
    let kind: Int
    @Environment(\.vesperaLanguage) private var language
    @ViewBuilder func body(content: Content) -> some View {
        switch kind {
        case 0: content.help(Text(verbatim:Localizer.text(message,language:language)))
        case 1: content.accessibilityLabel(Text(verbatim:Localizer.text(message,language:language)))
        default: content.accessibilityValue(Text(verbatim:Localizer.text(message,language:language)))
        }
    }
}
@MainActor extension Button where Label == VText {
    init(v title: VMessage, role: ButtonRole? = nil, action: @escaping () -> Void) { self.init(role:role,action:action,label:{VText(title)}) }
    init(value title: String, role: ButtonRole? = nil, action: @escaping () -> Void) { self.init(role:role,action:action,label:{VText(value:title)}) }
}
@MainActor extension Toggle where Label == VText {
    init(v title: VMessage, isOn: Binding<Bool>) { self.init(isOn:isOn,label:{VText(title)}) }
}
@MainActor extension Label where Title == VText, Icon == Image {
    init(v title: VMessage, systemImage: String) { self.init(title:{VText(title)},icon:{Image(systemName:systemImage)}) }
    init(value title: String, systemImage: String) { self.init(title:{VText(value:title)},icon:{Image(systemName:systemImage)}) }
}
@MainActor extension TextField where Label == VText {
    init(v title: VMessage, text: Binding<String>) { self.init(text:text,label:{VText(title)}) }
}
@MainActor extension Menu where Label == VText {
    init(v title: VMessage, @ViewBuilder content: () -> Content) { self.init(content:content,label:{VText(title)}) }
}

struct LanguageControls: View {
    @ObservedObject var store: LanguageStore
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            StudioPicker("Язык",selection:$store.language,options:AppLanguage.allCases,title:{$0.title})
            VText("Изменяется только интерфейс. Текст писем и названия папок остаются прежними.")
                .font(.system(size:10,design:.monospaced))
        }
    }
}

@MainActor enum LocalizationProof {
    static func write(to directory: URL) async throws {
        let fixture = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("work/localization-proof-\(UUID().uuidString)")
        let library = LibrarySession(repository:LibraryRepository(directory:fixture))
        defer { try? FileManager.default.removeItem(at:fixture) }
        library.draft.buffer.text = "Дорогой друг,\nWords bloom in the dark.\nЯщик · Сохранить · Чернила — это текст письма."
        _ = library.renameDocument(library.activeDocumentID!,to:"Моё письмо / My letter")
        let sound = TypewriterSoundController(preferences:MemoryAppearancePreferences(),output:SilentTypewriterOutput())
        for language in AppLanguage.allCases {
            for size in [CGSize(width:680,height:620),CGSize(width:900,height:700),CGSize(width:1200,height:800)] {
                let settings = LanguageStore(preferences:MemoryAppearancePreferences()); settings.language = language
                let store = ThemeStore(defaults:MemoryAppearancePreferences())
                let view = EditorView(previewStudio:true,previewLight:true,appearance:store,buffer:library.draft.buffer,draftSession:library.draft,library:library,sound:sound)
                try await render(AnyView(view.vesperaLocalized(store:settings)),size:size,name:"studio-\(language.rawValue)-\(Int(size.width))x\(Int(size.height))",to:directory)
            }
            let settings = LanguageStore(preferences:MemoryAppearancePreferences()); settings.language = language
            let store = ThemeStore(defaults:MemoryAppearancePreferences())
            for section in ["Язык","Оформление и свет","Бумага и чернила","Кошечка"] {
                let view = EditorView(previewStudio:true,previewLight:true,appearance:store,buffer:library.draft.buffer,draftSession:library.draft,library:library,sound:sound,studioSearch:Localizer.text(section,language:language))
                let slug = ["Язык":"language","Оформление и свет":"light","Бумага и чернила":"paper","Кошечка":"carriage"][section]!
                try await render(AnyView(view.vesperaLocalized(store:settings)),size:CGSize(width:900,height:700),name:"\(slug)-\(language.rawValue)",to:directory)
            }
            let libraryView = EditorView(previewLight:true,appearance:store,buffer:library.draft.buffer,draftSession:library.draft,library:library,previewLibrary:true,sound:sound)
            try await render(AnyView(libraryView.vesperaLocalized(store:settings)),size:CGSize(width:900,height:700),name:"library-\(language.rawValue)",to:directory)
        }
    }
    private static func render(_ view: AnyView, size: CGSize, name: String, to directory: URL) async throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let host = NSHostingView(rootView:view.frame(width:size.width,height:size.height))
        host.frame = NSRect(origin:.zero,size:size)
        let window = NSWindow(contentRect:host.frame,styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = host; defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded(); try await Task.sleep(for:.milliseconds(300))
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds) else { throw LetterExportError.rendering }
        host.cacheDisplay(in:host.bounds,to:bitmap)
        guard let data = bitmap.representation(using:.png,properties:[:]) else { throw LetterExportError.rendering }
        try data.write(to:directory.appendingPathComponent(name+".png"))
    }
}
