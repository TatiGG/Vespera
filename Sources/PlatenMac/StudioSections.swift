import SwiftUI
import AppKit

enum StudioSection: String, CaseIterable, Identifiable {
    case paper, carriage, appearance, sound, decorations, atmosphere, language, backup
    var id: String { rawValue }
    var title: String {
        switch self {
        case .paper: return "Бумага и чернила"
        case .carriage: return "Каретка"
        case .appearance: return "Оформление и свет"
        case .sound: return "Звук и печать"
        case .decorations: return "Украшения"
        case .atmosphere: return "Атмосфера"
        case .language: return "Язык"
        case .backup: return "Резервная копия"
        }
    }
    func matches(_ text: String) -> Bool {
        let query = text.trimmingCharacters(in:.whitespacesAndNewlines)
        if query.isEmpty || title.localizedCaseInsensitiveContains(query) || Localizer.text(title,language:.en).localizedCaseInsensitiveContains(query) { return true }
        let englishKeywords: String
        switch self {
        case .paper: englishKeywords = "paper ink cream parchment charcoal burgundy aging intensity frame rose victorian"
        case .carriage: englishKeywords = "carriage cat she-devil devil ears horns show typewriter"
        case .appearance: englishKeywords = "appearance theme classic gothic romance light nightlight color warm amber red burgundy brightness width follow"
        case .sound: englishKeywords = "sound typewriter keys enter bell profile volume mute"
        case .decorations: englishKeywords = "decorations roses thorns heart ornaments"
        case .atmosphere: englishKeywords = "atmosphere motion roses effects glow focus ambient volume reduce motion"
        case .language: englishKeywords = "язык русский russian english language"
        case .backup: englishKeywords = "backup restore library save"
        }
        if englishKeywords.localizedCaseInsensitiveContains(query) { return true }
        switch self {
        case .language: return false
        case .paper: return LetterAppearanceControls.matches(query)
        case .carriage: return CarriageControls.matches(query) || "Показывать машинку".localizedCaseInsensitiveContains(query)
        case .appearance: return AppearanceControls.matches(query)
        case .sound: return TypewriterSoundControls.matches(query)
        case .decorations: return DecorationControls.matches(query)
        case .atmosphere: return AtmosphereControls.matches(query)
        case .backup: return "Резервная копия сохранить восстановить backup".localizedCaseInsensitiveContains(query)
        }
    }
    static func visible(query: String, hasSound: Bool, hasLibrary: Bool) -> [Self] {
        allCases.filter { ($0 != .sound || hasSound) && ($0 != .backup || hasLibrary) && $0.matches(query) }
    }
}

@MainActor final class StudioDisclosureState: ObservableObject {
    @Published private(set) var expanded: Set<StudioSection>
    init(expanded: Set<StudioSection> = []) { self.expanded = expanded }
    func toggle(_ section: StudioSection) {
        if expanded.contains(section) { expanded.remove(section) } else { expanded.insert(section) }
    }
    func reveal(_ sections: [StudioSection]) { expanded.formUnion(sections) }
}

/// One native action for the entire header; no nested arrow/title gestures.
final class StudioHeaderControl: NSButton {
    var activate: (() -> Void)?
    var section: StudioSection = .paper
    var expanded = false
    override var acceptsFirstResponder: Bool { isEnabled }
    override init(frame: NSRect) {
        super.init(frame:frame)
        target = self; action = #selector(activateSection(_:))
        setButtonType(.momentaryPushIn)
        isBordered = false; alignment = .left; imagePosition = .imageLeft
        font = .monospacedSystemFont(ofSize:14,weight:.regular)
    }
    required init?(coder: NSCoder) { super.init(coder:coder) }
    @objc private func activateSection(_ sender: Any?) { activate?() }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        performClick(nil)
        return true
    }
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command,.control,.option]).isEmpty && [UInt16(49),36,76].contains(event.keyCode) { performClick(nil) }
        else { super.keyDown(with:event) }
    }
}
struct StudioSectionHeader: NSViewRepresentable {
    @Environment(\.vesperaLanguage) private var language
    let section: StudioSection
    let expanded: Bool
    let color: NSColor
    var toggle: () -> Void
    func makeNSView(context: Context) -> StudioHeaderControl { StudioHeaderControl(frame:.zero) }
    func updateNSView(_ button: StudioHeaderControl, context: Context) {
        button.section = section; button.expanded = expanded; button.activate = toggle
        button.title = "  " + Localizer.text(section.title,language:language)
        button.attributedTitle = NSAttributedString(string:button.title,attributes:[.font:NSFont.monospacedSystemFont(ofSize:14,weight:.regular),.foregroundColor:color])
        button.contentTintColor = color
        button.image = NSImage(systemSymbolName:expanded ? "chevron.down" : "chevron.right",accessibilityDescription:nil)?.withSymbolConfiguration(.init(pointSize:10,weight:.medium))
        button.setAccessibilityIdentifier("studio.section." + section.rawValue)
        button.setAccessibilityLabel(Localizer.text(section.title,language:language))
        button.setAccessibilityValue(Localizer.text(expanded ? "Развёрнуто" : "Свёрнуто",language:language))
        button.toolTip = Localizer.text("Раскрыть или свернуть раздел. Space / Enter.",language:language)
    }
}

struct StudioActionButtonStyle: ButtonStyle {
    @Environment(\.platenTheme) private var theme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size:12,design:.monospaced)).frame(minHeight:18)
            .padding(.horizontal,10).padding(.vertical,7)
            .foregroundStyle(theme.palette.panelText)
            .background(theme.palette.bronze.opacity(configuration.isPressed ? 0.22 : 0.09),in:RoundedRectangle(cornerRadius:4))
    }
}

/// Shared borderless native choice control; titles and binding values remain explicit.
struct StudioNativePicker: NSViewRepresentable {
    @Environment(\.vesperaLanguage) private var language
    let titles: [String]
    let selected: Int
    let theme: Theme
    var choose: (Int) -> Void
    final class Coordinator: NSObject {
        var choose: (Int) -> Void
        init(choose: @escaping (Int) -> Void) { self.choose = choose }
        @objc func changed(_ sender: NSPopUpButton) { choose(sender.indexOfSelectedItem) }
    }
    func makeCoordinator() -> Coordinator { Coordinator(choose:choose) }
    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame:.zero,pullsDown:false)
        button.isBordered = false
        button.font = .monospacedSystemFont(ofSize:12,weight:.regular)
        button.target = context.coordinator; button.action = #selector(Coordinator.changed(_:))
        return button
    }
    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.choose = choose
        let displayedTitles = titles.map { Localizer.text($0,language:language) }
        if button.itemTitles != displayedTitles { button.removeAllItems(); button.addItems(withTitles:displayedTitles) }
        button.appearance = NSAppearance(named:theme == .gothicRomance ? .darkAqua : .aqua)
        for item in button.itemArray {
            item.attributedTitle = NSAttributedString(string:item.title,attributes:[.font:NSFont.monospacedSystemFont(ofSize:12,weight:.regular),.foregroundColor:NSColor(theme.palette.panelText)])
        }
        if button.itemArray.indices.contains(selected) { button.selectItem(at:selected) }
        button.synchronizeTitleAndSelectedItem()
        button.setAccessibilityValue(displayedTitles.indices.contains(selected) ? displayedTitles[selected] : "")
    }
}
struct StudioPicker<Option: Hashable>: View {
    let label: String
    @Binding var selection: Option
    let options: [Option]
    let title: (Option) -> String
    @Environment(\.platenTheme) private var theme
    init(_ label: String, selection: Binding<Option>, options: [Option], title: @escaping (Option) -> String) {
        self.label = label; _selection = selection; self.options = options; self.title = title
    }
    var body: some View {
        let titles = options.map(title)
        let width = min(200,max(96,(titles.map { NSAttributedString(string:$0,attributes:[.font:NSFont.monospacedSystemFont(ofSize:12,weight:.regular)]).size().width }.max() ?? 60)+28))
        HStack(spacing:8) {
            VText(value:label).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:8)
            StudioNativePicker(titles:titles,selected:options.firstIndex(of:selection) ?? 0,theme:theme) { index in
                if options.indices.contains(index) { selection = options[index] }
            }.frame(width:width,height:24).accessibilityLabel(label)
        }.font(.system(size:12,design:.monospaced)).foregroundStyle(theme.palette.panelText)
            .padding(.horizontal,10).padding(.vertical,4)
            .background(theme.palette.bronze.opacity(0.09),in:RoundedRectangle(cornerRadius:4))
    }
}

@MainActor enum StudioRedesignProof {
    static func write(to directory: URL) async throws {
        let fixture = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("work/studio-redesign-proof-\(UUID().uuidString)")
        let library = LibrarySession(repository:LibraryRepository(directory:fixture))
        defer { try? FileManager.default.removeItem(at:fixture) }
        let sound = TypewriterSoundController(preferences:MemoryAppearancePreferences(),output:SilentTypewriterOutput())
        for theme in Theme.allCases {
            for size in [CGSize(width:680,height:620),CGSize(width:900,height:700),CGSize(width:1200,height:800)] {
                let store = ThemeStore(defaults:MemoryAppearancePreferences()); store.theme = theme
                let view = EditorView(previewStudio:true,previewLight:true,appearance:store,buffer:library.draft.buffer,draftSession:library.draft,library:library,sound:sound)
                try await render(view:AnyView(view),name:"studio-\(theme.rawValue)-\(Int(size.width))x\(Int(size.height))",size:size,to:directory)
            }
        }
        for section in StudioSection.allCases {
            let store = ThemeStore(defaults:MemoryAppearancePreferences())
            let view = StudioPanelView(appearance:store,sound:sound,library:library,nightlight:.constant(true),showMachine:.constant(true),initialSearch:section == .carriage ? "Кошечка" : section.title,close:{})
            try await render(view:AnyView(view),name:"section-\(section.rawValue)",size:CGSize(width:480,height:700),to:directory)
        }
    }
    private static func render(view: AnyView, name: String, size: CGSize, to directory: URL) async throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let host = NSHostingView(rootView:view.environment(\.platenTheme,Theme.gothicRomance).frame(width:size.width,height:size.height))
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
