import SwiftUI

struct TypewriterSoundControls: View {
    @ObservedObject var sound: TypewriterSoundController
    @Environment(\.platenTheme) private var theme
    static func matches(_ query: String) -> Bool { query.isEmpty || "Звук классический мягкое скольжение отклик громкость клавиши Enter звонок выключить".localizedCaseInsensitiveContains(query) || "sound classic typewriter return glide bell volume".localizedCaseInsensitiveContains(query) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(v:"Звуки печатной машинки", isOn: binding(\.enabled)).toggleStyle(AppearanceToggleStyle())
            VText("Всё выключить: ⌘⇧M").font(.system(size: 10, design: .monospaced)).foregroundStyle(theme.palette.panelText.opacity(0.7))
            fixedRow("Звук машинки", "Классический")
            VText(value:sound.settings.profile == .erika ? "Erika 5: запись CC BY 4.0; звонок CC0. Благодарности — в About." : "Собственный синтез — без сторонних записей").font(.system(size:10,design:.monospaced)).foregroundStyle(theme.palette.panelText.opacity(0.7))
            volume("Общая громкость", \.masterVolume)
            volume("Клавиши и удаление", \.keyVolume)
            fixedRow("Перевод строки", "Мягкое скольжение")
            volume("Громкость перевода строки", \.enterVolume)
            Button(v:"Прослушать перевод строки") { sound.previewReturn() }.buttonStyle(StudioActionButtonStyle())
            Toggle(v:"Звонок перед концом строки", isOn: binding(\.bellEnabled)).toggleStyle(AppearanceToggleStyle())
            volume("Громкость звонка", \.bellVolume)
            Stepper(value:binding(\.bellCharacters),in:1...30) {
                VText("Звонок за \(sound.settings.bellCharacters) симв.")
            }.accessibilityIdentifier("sound.bellCharacters")
            VText("Для пропорционального шрифта — по средней ширине знака").font(.system(size:10,design:.monospaced)).foregroundStyle(theme.palette.panelText.opacity(0.7))
            Button(v:"Прослушать звонок") { sound.previewBell() }.buttonStyle(StudioActionButtonStyle())
            if let error = sound.errorMessage, sound.settings.enabled {
                VText(value:error).foregroundStyle(theme == .gothicRomance ? Color(hex: 0xEE8893) : theme.palette.panelText)
                Button(v:"Повторить подключение аудио") { sound.prepare() }.buttonStyle(.plain)
            }
        }.font(.system(size: 12, design: .monospaced)).padding(.vertical, 8)
    }
    private func fixedRow(_ label: String, _ value: String) -> some View {
        HStack {
            VText(value:label)
            Spacer(minLength:8)
            VText(value:value).multilineTextAlignment(.trailing)
        }.padding(.horizontal,10).padding(.vertical,8)
            .background(theme.palette.bronze.opacity(0.09),in:RoundedRectangle(cornerRadius:4))
    }
    private func volume(_ title: String, _ key: WritableKeyPath<TypewriterSoundSettings, Double>) -> some View {
        VStack(spacing: 4) {
            HStack { VText(value:title); Spacer(); VText("\(Int(sound.settings[keyPath: key] * 100))%") }
            AppearanceSlider(value: binding(key), range: 0...1).accessibilityLabel(title)
        }
    }
    private func binding<T>(_ key: WritableKeyPath<TypewriterSoundSettings, T>) -> Binding<T> {
        Binding(get: { sound.settings[keyPath: key] }, set: { value in var next = sound.settings; next[keyPath: key] = value; sound.update(next) })
    }
}

@MainActor enum SoundRedesignProof {
    static func write(to directory: URL, profile: TypewriterProfile = .gothic) async throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let sound = TypewriterSoundController(preferences:MemoryAppearancePreferences(),output:SilentTypewriterOutput())
        var settings = sound.settings; settings.profile = profile; sound.update(settings)
        for language in AppLanguage.allCases {
            let languages = LanguageStore(preferences:MemoryAppearancePreferences()); languages.language = language
            for size in [CGSize(width:680,height:620),CGSize(width:900,height:700),CGSize(width:1200,height:800)] {
                let store = ThemeStore(defaults:MemoryAppearancePreferences())
                let view = EditorView(previewStudio:true,previewLight:true,appearance:store,sound:sound,studioSearch:Localizer.text("Звук и печать",language:language)).vesperaLocalized(store:languages)
                try await CarriageGalleryProof.render(AnyView(view),name:"sound-\(language.rawValue)-\(Int(size.width))x\(Int(size.height))",size:size,to:directory)
            }
            let store = ThemeStore(defaults:MemoryAppearancePreferences())
            let controls = TypewriterSoundControls(sound:sound).padding(32).frame(width:560,height:860,alignment:.top).background(store.theme.palette.panel).foregroundStyle(store.theme.palette.panelText).environment(\.platenTheme,store.theme).vesperaLocalized(store:languages)
            try await CarriageGalleryProof.render(AnyView(controls),name:"sound-controls-\(language.rawValue)",size:CGSize(width:560,height:860),to:directory)
        }
        try SoundQualityProof.write(to:directory)
    }
}
