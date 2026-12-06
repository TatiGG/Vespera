import SwiftUI
import AppKit

struct AppReleaseInfo: Equatable {
    let version: String
    let build: String
    static let support = "pr.tamedvedeva@gmail.com"
    static var bundled: [String:Any] {
        guard let url = AppResources.bundle.url(forResource:"AppInfo",withExtension:"plist"),let data = try? Data(contentsOf:url),
              let info = try? PropertyListSerialization.propertyList(from:data,format:nil) as? [String:Any] else { return [:] }
        return info
    }
    static func publicURL(key: String) -> URL? {
        guard let value = bundled[key] as? String, let url = URL(string:value), url.scheme == "https", let host = url.host, !host.isEmpty else { return nil }
        return url
    }
    init(info: [String:Any] = Bundle.main.infoDictionary ?? [:]) {
        version = info["CFBundleShortVersionString"] as? String ?? Self.bundled["CFBundleShortVersionString"] as? String ?? "—"
        build = info["CFBundleVersion"] as? String ?? Self.bundled["CFBundleVersion"] as? String ?? "—"
    }
}

@MainActor final class AboutVesperaWindow: NSObject, NSWindowDelegate {
    static let shared = AboutVesperaWindow()
    private(set) var window: NSWindow?
    func updateTitle(language: AppLanguage) { window?.title = Localizer.text("О Vespera",language:language) }
    func show() {
        let window = prepareWindow()
        window.title = Localizer.current("О Vespera")
        window.makeKeyAndOrderFront(nil)
    }
    @discardableResult func prepareWindow() -> NSWindow {
        if let window { return window }
        let available = NSScreen.main?.visibleFrame.size
        let screen = (available?.width ?? 0) > 0 && (available?.height ?? 0) > 0 ? available! : NSSize(width:800,height:740)
        let size = NSSize(width:max(460,min(560,screen.width-80)),height:max(420,min(640,screen.height-80)))
        let window = NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.title = Localizer.current("О Vespera")
        window.contentMinSize = NSSize(width:460,height:420)
        window.appearance = NSAppearance(named:.darkAqua)
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(Theme.gothicRomance.palette.panel)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView:AboutVesperaView().vesperaLocalized(store:LanguageStore.shared))
        window.delegate = self; window.center(); self.window = window
        return window
    }
}

struct AboutVesperaView: View {
    var info = AppReleaseInfo()
    @State private var licenses: Bool
    init(info: AppReleaseInfo = AppReleaseInfo(), licensesInitiallyExpanded: Bool = false) {
        self.info = info; _licenses = State(initialValue:licensesInitiallyExpanded)
    }
    @State private var privacy = false
    @Environment(\.vesperaLanguage) private var language
    private let theme = Theme.gothicRomance
    var body: some View {
        ZStack {
            theme.palette.panel
            HStack(alignment:.top) {
                RoseAndThorns(roses:true,thorns:true).frame(width:42,height:180).padding(.top,75)
                Spacer()
                RoseAndThorns(roses:true,thorns:true).frame(width:42,height:180).rotationEffect(.degrees(180)).padding(.top,190)
            }.opacity(0.7).allowsHitTesting(false).accessibilityHidden(true)
            ScrollView {
                VStack(spacing:18) {
                    if let url = AppResources.bundle.url(forResource:"AppIcon-1024",withExtension:"png"),let image = NSImage(contentsOf:url) {
                        Image(nsImage:image).resizable().frame(width:80,height:80).accessibilityHidden(true)
                    }
                    Text(AppBrand.name).font(.system(size:48,weight:.regular,design:.serif))
                    VText("Версия \(info.version)").font(.system(size:12,design:.monospaced)).foregroundStyle(theme.palette.bronze)
                    VText("Там, где тишина становится словами").font(.system(size:19,design:.serif)).multilineTextAlignment(.center)
                    VText("Тихое пространство для писем и историй. Локальная библиотека, оформление бумаги и чернил, механическое звучание и экспорт PDF, PNG и TXT.")
                        .font(.system(size:12,design:.monospaced)).multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
                    VText("Бесплатно · Без подписок, покупок и рекламы").font(.system(size:11,design:.monospaced)).foregroundStyle(theme.palette.bronze).multilineTextAlignment(.center)
                    VStack(spacing:6) {
                        VText("Поддержка").font(.system(size:11,design:.monospaced))
                        Link(AppReleaseInfo.support,destination:URL(string:"mailto:"+AppReleaseInfo.support)!).font(.system(size:12,design:.monospaced))
                    }
                    if let copyright = AppReleaseInfo.bundled["NSHumanReadableCopyright"] as? String, !copyright.isEmpty {
                        Text(copyright).font(.system(size:10,design:.monospaced)).multilineTextAlignment(.center)
                    } else {
                        VText("Звуки: Work With Sounds / Konrad Gutkowski — CC BY 4.0. Звонок: _stubb — CC0. Подробности об авторских правах — в лицензиях.")
                            .font(.system(size:10,design:.monospaced)).foregroundStyle(theme.palette.bronze).multilineTextAlignment(.center)
                    }
                    if let url = AppReleaseInfo.publicURL(key:"VesperaSupportURL") { Link(Localizer.text("Сайт поддержки",language:language),destination:url).font(.system(size:12,design:.monospaced)) }
                    if let url = AppReleaseInfo.publicURL(key:"VesperaPrivacyPolicyURL") { Link(Localizer.text("Политика конфиденциальности",language:language),destination:url).font(.system(size:12,design:.monospaced)) }
                    Divider().overlay(theme.palette.bronze.opacity(0.4))
                    disclosure("Лицензии и благодарности",isOpen:$licenses)
                    if licenses {
                        Text(AppAcknowledgements.text(language:language)).font(.system(size:11,design:.monospaced)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                        VText("Обработка в Vespera: выравнивание громкости без усиления, удаление DC и плавные края буферов в памяти. Исходные WAV сохранены.").font(.system(size:11,design:.monospaced))
                        VText("Декор, текстуры и синтез звука созданы для Vespera. Используются системные шрифты и компоненты Apple; файлы сторонних шрифтов не поставляются.").font(.system(size:11,design:.monospaced))
                    }
                    disclosure("Конфиденциальность",isOpen:$privacy)
                    if privacy {
                        VText("Письма и настройки хранятся локально. В приложении нет аналитики, рекламы и обязательной регистрации. Экспорт и системное меню «Поделиться» запускаются вами; выбранный сервис обрабатывает переданные файлы по своим правилам.")
                            .font(.system(size:11,design:.monospaced)).textSelection(.enabled)
                    }
                }.padding(.horizontal,48).padding(.vertical,30).frame(maxWidth:.infinity)
            }
        }.foregroundStyle(theme.palette.text).tint(theme.palette.bronze).preferredColorScheme(.dark)
            .frame(minWidth:460,minHeight:420)
            .onChange(of:language) { AboutVesperaWindow.shared.updateTitle(language:$0) }
    }
    private func disclosure(_ title: String,isOpen: Binding<Bool>) -> some View {
        Button { isOpen.wrappedValue.toggle() } label: {
            HStack {
                Image(systemName:isOpen.wrappedValue ? "chevron.down" : "chevron.right").frame(width:12)
                VText(value:title)
                Spacer()
            }.font(.system(size:12,design:.monospaced)).padding(.vertical,8).contentShape(Rectangle())
        }.buttonStyle(.plain).vAccessibilityValue(value:isOpen.wrappedValue ? "Раскрыто" : "Свёрнуто")
    }
}

enum AppAcknowledgements {
    static func text(language: AppLanguage) -> String {
        if language == .en, let url = AppResources.bundle.url(forResource:"Credits.en",withExtension:"txt"), let text = try? String(contentsOf:url,encoding:.utf8) { return text }
        return ErikaResources.credits
    }
}
