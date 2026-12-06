import SwiftUI
import AppKit

private let mint = Color(red: 0.75, green: 0.87, blue: 0.64)

// Deterministic, original fibers; no image assets or reference pixels are used.
struct PaperSurface: View {
    @Environment(\.platenTheme) private var theme
    var light = false
    var body: some View {
        ZStack {
            (light ? theme.palette.panel : theme.palette.surface)
            Canvas { context, size in
                var seed: UInt64 = 19283
                func random() -> Double {
                    seed = seed &* 6364136223846793005 &+ 1
                    return Double(seed >> 33) / Double(UInt32.max >> 1)
                }
                for _ in 0..<Int(size.width * size.height / 100) {
                    let x = random() * size.width, y = random() * size.height
                    let length = 0.4 + random() * 1.5
                    var fiber = Path()
                    fiber.move(to: CGPoint(x: x, y: y))
                    fiber.addLine(to: CGPoint(x: x + length, y: y + random() - 0.5))
                    context.stroke(fiber, with: .color((random() > 0.5 ? Color.black : Color.white).opacity(light ? 0.12 : 0.09)), lineWidth: 0.5)
                }
            }
            LinearGradient(colors: [.white.opacity(0.035), .clear, .black.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }.allowsHitTesting(false)
    }
}

struct MechanismView: View {
    @Environment(\.platenTheme) private var theme
    var carriageX: CGFloat? = nil
    var compact = false
    var response: Double = 0
    var glow: Double = 0
    var body: some View {
        ZStack {
            Rectangle().fill(LinearGradient(colors: [.black, theme.palette.railReflection, .black], startPoint: .top, endPoint: .bottom)).frame(height: 27).shadow(color: .black.opacity(0.5), radius: 8, y: 7)
            HStack { collar; Spacer(); collar }.padding(.horizontal, 18)
            GeometryReader { geo in
                ZStack {
            ZStack {
                Capsule().fill(LinearGradient(colors: [theme.palette.capsule, theme == .classic ? Color(white: 0.20) : Color(hex: 0x171416)], startPoint: .top, endPoint: .bottom))
                Capsule().stroke(.white.opacity(0.075), lineWidth: 1).padding(1)
                HStack(spacing: 10) {
                    Circle().fill(theme == .classic ? Color(red: 0.45, green: 0.8, blue: 0.32) : Color(hex: 0xE34455)).shadow(color: theme.palette.accent.opacity(0.7), radius: 4)
                    Circle().fill(theme == .classic ? Color.orange : Color(hex: 0x921F32))
                    Circle().fill(Color(red: 0.16, green: 0.12, blue: 0.10))
                    Spacer()
                }.frame(height: 8).padding(.horizontal, 24)
            }.frame(width: 188, height: 74)
                .overlay(Capsule().stroke(Color(hex:0xE34455).opacity(glow*0.35),lineWidth:1).shadow(color:Color(hex:0xE34455).opacity(glow*0.45),radius:8))
                .scaleEffect(x:1,y:1-response*0.014).offset(y:response*0.6)
                .shadow(color: .black.opacity(0.45), radius: 7, y: 7)
            VStack(spacing: 0) {
                Rectangle().fill(LinearGradient(colors: [Color(white: 0.21), .black], startPoint: .top, endPoint: .bottom)).frame(width: 31, height: 8)
                Rectangle().fill(Color(white: 0.12)).frame(width: 7, height: 31)
                RoundedRectangle(cornerRadius: 1).fill(theme == .classic ? Color(red: 0.98, green: 0.79, blue: 0.43) : Color(hex: 0xE34455)).frame(width: 32, height: 3)
            }.offset(y: -57 + response*0.5)
                }.scaleEffect(compact ? 0.78 : 1)
                    .position(x: carriageX ?? geo.size.width / 2, y: geo.size.height / 2)
            }

        }.frame(height: 150).vAccessibilityLabel("Машинка на металлическом рельсе")
    }
    private var collar: some View { RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.055)).frame(width: 19, height: 39) }
}

// The bottom point is the lamp, the upper edge fades into the fixed paper.
struct LightBeam: View {
    var color: LightColor = .warm
    var brightness: Double = 1
    var writing = false
    // Original analytic light field: narrow at the lamp, feathered and fading above.
    private static func makeField(_ color: LightColor, writing: Bool = false) -> CGImage {
        let rgb = writing ? (color.writingRGB.red, color.writingRGB.green, color.writingRGB.blue) : color.rgb
        let width = 720, height = 720
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            let t = Double(y) / Double(height - 1)
            let radius = 0.018 + 0.47 * pow(1 - t, 0.82)
            let intensity = 0.92 * pow(t, 2.4)
            for x in 0..<width {
                let distance = abs(Double(x) / Double(width - 1) - 0.5)
                let edge = max(0, min(1, (radius - distance) / (0.028 + radius * 0.15)))
                let alpha = intensity * edge * edge * (3 - 2 * edge)
                let i = (y * width + x) * 4
                pixels[i] = UInt8(255 * rgb.0 * alpha)
                pixels[i + 1] = UInt8(255 * rgb.1 * alpha)
                pixels[i + 2] = UInt8(255 * rgb.2 * alpha)
                pixels[i + 3] = UInt8(255 * alpha)
            }
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    }
    private static let fields = Dictionary(uniqueKeysWithValues: LightColor.allCases.map { ($0, makeField($0)) })
    private static let deepRed = makeField(.red, writing: true)
    var body: some View {
        Image(decorative: writing && color == .red ? Self.deepRed : Self.fields[color]!, scale: 1).resizable().interpolation(.high).opacity(min(1, max(0, brightness))).allowsHitTesting(false)
    }
}

struct LaunchSplashView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var presentation = LaunchPresentation()
    var still = false
    var onFinished: () -> Void = {}
    var body: some View {
        GeometryReader { geometry in
            let composition = LaunchComposition(size:geometry.size)
            ZStack {
                PaperSurface()
                LinearGradient(colors:[Color(hex:0x100C10).opacity(0.65),Color(hex:0x270E19).opacity(0.60),Color(hex:0x100C10).opacity(0.7)],startPoint:.top,endPoint:.bottom)
                LightBeam(color:.red,brightness:0.56)
                    .frame(width:geometry.size.width*0.92,height:geometry.size.height*0.65)
                    .position(x:geometry.size.width/2,y:composition.railY-geometry.size.height*0.325)
                    .opacity(still || presentation.light ? 1 : 0)
                LaunchFlourishes().opacity(still || presentation.ornaments ? 1 : 0)
                Text(AppBrand.name).font(.custom("Georgia-Italic",size:composition.titleSize)).tracking(1.5)
                    .foregroundStyle(Color(hex:0xE4D5BE))
                    .shadow(color:Color(hex:0x921F32).opacity(0.28),radius:26,y:8)
                    .minimumScaleFactor(0.7).lineLimit(1)
                    .frame(width:composition.title.width,height:composition.title.height)
                    .position(x:composition.title.midX,y:composition.title.midY)
                    .opacity(still || presentation.title ? 1 : 0)
                Text(AppBrand.subtitle).font(.system(size:11,weight:.regular,design:.monospaced)).tracking(3.0)
                    .foregroundStyle(Color(hex:0xB59A79)).lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width:composition.subtitle.width,height:composition.subtitle.height)
                    .position(x:composition.subtitle.midX,y:composition.subtitle.midY)
                    .opacity(still || presentation.title ? 1 : 0)
                Text(AppBrand.invitation).font(.custom("Georgia-Italic",size:18))
                    .foregroundStyle(Color(hex:0xE4D5BE).opacity(0.72)).lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width:composition.invitation.width,height:composition.invitation.height)
                    .position(x:composition.invitation.midX,y:composition.invitation.midY)
                    .opacity(still || presentation.title ? 1 : 0)
                MechanismView(compact:true).frame(width:min(geometry.size.width*0.64,760),height:120)
                    .position(x:geometry.size.width/2,y:composition.railY)
                    .opacity(still || presentation.ornaments ? 0.75 : 0)
                Button { presentation.finish(onFinished) } label: {
                    VText("Начать писать").frame(width:composition.skip.width,height:composition.skip.height).contentShape(Rectangle())
                }
                    .font(.system(size:11,design:.monospaced)).foregroundStyle(Color(hex:0xB59A79))
                    .buttonStyle(.plain).keyboardShortcut(.defaultAction)
                    .vHelp("Пропустить заставку (Enter или Escape)")
                    .frame(width:composition.skip.width,height:composition.skip.height)
                    .position(x:composition.skip.midX,y:composition.skip.midY)
            }.environment(\.platenTheme,Theme.gothicRomance)
        }.task { if !still { await presentation.play(reduceMotion:reduceMotion,finished:onFinished) } }
            .onExitCommand { presentation.finish(onFinished) }
    }
}

struct StudioPanelView: View {
    @Environment(\.platenTheme) private var theme
    @Environment(\.vesperaLanguageStore) private var languageStore
    @ObservedObject var appearance: ThemeStore
    var sound: TypewriterSoundController? = nil
    var library: LibrarySession? = nil
    private var ink: Color { theme.palette.panelText }
    @Binding var nightlight: Bool
    @Binding var showMachine: Bool
    @Binding var letterAppearance: LetterAppearance?
    var close: () -> Void
    @State private var search = ""
    @StateObject private var disclosures: StudioDisclosureState
    @FocusState private var searchFocused: Bool
    init(appearance: ThemeStore, sound: TypewriterSoundController? = nil, library: LibrarySession? = nil, nightlight: Binding<Bool>, showMachine: Binding<Bool>, initialSearch: String = "", letterAppearance: Binding<LetterAppearance?> = .constant(nil), disclosures: StudioDisclosureState? = nil, close: @escaping () -> Void) {
        self.appearance = appearance
        _disclosures = StateObject(wrappedValue:disclosures ?? StudioDisclosureState())
        self.sound = sound
        self.library = library
        _nightlight = nightlight
        _showMachine = showMachine
        _letterAppearance = letterAppearance
        _search = State(initialValue: initialSearch)
        self.close = close
    }
    private var visibleSections: [StudioSection] {
        StudioSection.visible(query:search,hasSound:sound != nil,hasLibrary:library != nil)
    }
    private func foldingSection<Content: View>(_ section: StudioSection, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment:.leading,spacing:0) {
            StudioSectionHeader(section:section,expanded:disclosures.expanded.contains(section),color:NSColor(ink)) { disclosures.toggle(section) }
                .frame(maxWidth:.infinity).frame(height:44)
            if disclosures.expanded.contains(section) {
                content().padding(.leading,20).padding(.top,8).padding(.bottom,16)
            }
            Rectangle().fill(theme.palette.bronze.opacity(0.27)).frame(height:0.5)
        }
    }
    private func revealSearch() {
        guard !search.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        disclosures.reveal(visibleSections)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    VText("Studio").font(.system(size: 20, design: .monospaced))
                    VText("Устройтесь по-своему").font(.system(size: 11, design: .monospaced)).foregroundStyle(ink.opacity(0.65))
                }
                Spacer()
                Button(action: close) { Image(systemName: "xmark").frame(width: 28, height: 28) }.buttonStyle(.plain).vHelp("Закрыть Studio (Escape)").vAccessibilityLabel("Закрыть Studio")
            }.padding(.top, 22).padding(.bottom, 18)
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundStyle(ink.opacity(0.55))
                TextField(v:"Найти настройку…", text: $search).textFieldStyle(.plain).focused($searchFocused)
            }.font(.system(size: 13, design: .monospaced)).padding(.bottom, 16)
            Rectangle().fill(theme.palette.bronze.opacity(0.35)).frame(height: 0.5)
            ScrollView {
                VStack(alignment:.leading,spacing:6) {
                    ForEach(visibleSections) { section in
                        foldingSection(section) {
                            switch section {
                            case .language: LanguageControls(store:languageStore)
                            case .paper: LetterAppearanceControls(appearance:$letterAppearance)
                            case .carriage:
                                VStack(alignment:.leading,spacing:14) {
                                    CarriageControls(store:appearance)
                                    Toggle(v:"Показывать машинку",isOn:$showMachine).toggleStyle(AppearanceToggleStyle())
                                }
                            case .appearance: AppearanceControls(store:appearance,query:"",nightlight:$nightlight)
                            case .sound: if let sound { TypewriterSoundControls(sound:sound) }
                            case .decorations: DecorationControls(store:appearance)
                            case .atmosphere: AtmosphereControls(store:appearance,sound:sound)
                            case .backup: if let library { LibraryBackupControls(library:library,appearance:appearance,sound:sound) }
                            }
                        }
                    }
                    if visibleSections.isEmpty {
                        VText("Настройки не найдены").font(.system(size:13,design:.monospaced)).padding(.vertical,24)
                    }
                    VText("Меньше шума. Больше ваших слов.").font(.system(size:10,design:.monospaced))
                        .foregroundStyle(ink.opacity(0.5)).padding(.top,16).padding(.bottom,30)
                }.font(.system(size:12,design:.monospaced))
                    .buttonStyle(StudioActionButtonStyle()).tint(theme.palette.bronze)
                    .padding(.top,12).padding(.trailing,18)
            }.scrollIndicators(.automatic)
        }.padding(.horizontal, 32).foregroundStyle(ink).background(PaperSurface(light: true))
            .onExitCommand(perform: close).onAppear { searchFocused = true; revealSearch() }
            .onChange(of: search) { _ in revealSearch() }
    }
}

// Fixed surface geometry. Measured text insertion coordinates move only the carriage.
// PaperSurface, the writing area, ornaments, and the rail never follow the cursor.
struct EditorLayout {
    let size: CGSize
    var railY: CGFloat { size.height * 0.88 }
    var carriageX: CGFloat { min(max(size.width * 0.165, 96), 210) }
    var lampY: CGFloat { railY - 30 }
    var inputY: CGFloat { railY - 115 }
    var editorHeight: CGFloat { 50 } // Ends above the upright mechanism, even with wrapped text.
    var panelWidth: CGFloat { size.width >= 900 ? size.width * 0.53 : size.width - 40 }
}

struct EditorView: View {
    @StateObject private var appearance: ThemeStore
    private var letterAppearance: LetterAppearance? { buffer.letterAppearance }
    init(previewStudio: Bool = false, previewLight: Bool? = nil, appearance: ThemeStore = ThemeStore(), buffer: EditorBuffer = EditorBuffer(), draftSession: DraftSession? = nil, library: LibrarySession? = nil, previewLibrary: Bool = false, sound: TypewriterSoundController? = nil, studioSearch: String = "", letterAppearance: LetterAppearance? = nil, decorationPreviewTime: TimeInterval? = nil, libraryQuery: String = "", libraryLocation: LibraryLocation = .all, librarySearch: LibrarySearchController? = nil) {
        self.libraryQuery = libraryQuery; self.libraryLocation = libraryLocation; self.librarySearch = librarySearch
        self.decorationPreviewTime = decorationPreviewTime
        if let letterAppearance { buffer.letterAppearance = letterAppearance }
        self.studioSearch = studioSearch
        self.sound = sound
        self.library = library
        self.previewLibrary = previewLibrary
        self.draftSession = draftSession
        self.previewStudio = previewStudio
        self.previewLight = previewLight
        _appearance = StateObject(wrappedValue: appearance)
        _buffer = StateObject(wrappedValue: buffer)
    }
    @Environment(\.vesperaLanguage) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("nightlight") private var nightlight = true
    @AppStorage("showMachine") private var showMachine = true
    @State private var studio = false
    @State private var libraryPresented = false
    @State private var audioWindowActive = false
    @State private var atmosphereClient = UUID()
    @State private var statusPopoverOpen = false
    @StateObject private var sharing = LetterSharingController()
    @State private var exporting = false
    @State private var exportNotice: String?
    @State private var exportFailed = false
    @StateObject private var buffer: EditorBuffer
    @State private var caretX: CGFloat = 5
    @State private var carriageMotion = CarriageMotionTracker()
    @State private var typingFeedback = TypingFeedbackController()
    @FocusState private var studioFocused: Bool
    var studioSearch: String
    var decorationPreviewTime: TimeInterval?
    var sound: TypewriterSoundController?
    var library: LibrarySession?
    var libraryQuery: String
    var libraryLocation: LibraryLocation
    var librarySearch: LibrarySearchController?
    var previewLibrary = false
    var draftSession: DraftSession?
    var previewStudio = false
    var previewLight: Bool? = nil
    var body: some View {
        GeometryReader { geo in
            let theme = appearance.theme
            let focused = appearance.atmosphere.focusMode
            let lighting = FocusPresentation.lighting(appearance.editorLighting, enabled: focused)
            let lightPaper = letterAppearance.map { !$0.paperStyle.dark } ?? false
            let chrome = lightPaper ? Color(hex: 0x49343A) : (theme == .classic ? mint : theme.palette.bronze)
            let layout = EditorLayout(size: geo.size)
            let editorOriginX = max(60, layout.carriageX - 10)
            let carriageX = CarriageGeometry.position(caretX: caretX, editorOriginX: editorOriginX, windowWidth: geo.size.width)
            ZStack(alignment: .trailing) {
                ZStack(alignment: .topLeading) {
                    if let letterAppearance { LetterPaperSurface(appearance: letterAppearance) } else { PaperSurface() }
                    Color.clear.contentShape(Rectangle()).onTapGesture { buffer.requestFocus() }
                    ResponsiveWritingNightlight(theme: theme, lighting: lighting, enabled: previewLight ?? nightlight, layout: layout, carriageX: carriageX, feedback: typingFeedback, responseEnabled: appearance.atmosphere.mechanismResponse && !reduceMotion)
                    EdgeOrnaments(enabled: appearance.enabledDecorations, atmosphere: FocusPresentation.atmosphere(appearance.atmosphere), previewTime: decorationPreviewTime)
                    if let letterAppearance {
                        LetterFrameView(style: letterAppearance.frameStyle, dark: letterAppearance.paperStyle.dark)
                    }
                    if focused { FocusEdgeShade() }
                    VStack(alignment: .trailing, spacing: 12) {
                        HStack(spacing: 18) {
                            if focused {
                                Spacer()
                                Button { appearance.atmosphere.focusMode = false; buffer.requestFocus() } label: {
                                    Label(v:"Выйти из фокуса", systemImage:"arrow.up.left.and.arrow.down.right").font(.system(size:11,design:.monospaced))
                                }.buttonStyle(.plain).vHelp("Выйти из Focus Mode (Escape или Cmd+Shift+F)")
                            } else {
                            Button { if library?.refresh() == true || library?.errorMessage != nil { setLibrary(true) } } label: { Label(v:"Ящик", systemImage: "archivebox").padding(.horizontal, 17).padding(.vertical, 10) }
                                .buttonStyle(.plain).background(.white.opacity(0.055), in: Capsule()).disabled(library == nil).vHelp(value:library?.archive?.activeDocument.map { "Открыто: \($0.title)" } ?? "Открыть Ящик")
                            Spacer()
                            LetterActionButton(busy:exporting || sharing.busy, tint:NSColor(lightPaper ? chrome : Color(red:0.72,green:0.70,blue:0.62)), save:exportLetter, copyText:copyLetterText, share:shareLetter)
                                .frame(width:44,height:34)
                                .background(.white.opacity(0.055),in:Capsule())
                            }
                            Button { setStudio(true) } label: { Label(v:"Studio", systemImage: "sun.max").padding(.horizontal, 17).padding(.vertical, 10) }
                                .buttonStyle(.plain).background(.white.opacity(0.055), in: Capsule()).focused($studioFocused).keyboardShortcut(",", modifiers: .command)
                            if !focused {
                                AboutInformationButton(tint:NSColor(chrome))
                                    .frame(width:44,height:34)
                                    .background(.white.opacity(0.055),in:Capsule())
                            }
                        }.font(.system(size: 12, design: .monospaced)).foregroundStyle(chrome)
                        if !focused { VText("\(buffer.text.count) / 3 000").font(.system(size: 10, design: .monospaced)).tracking(1.4).foregroundStyle(lightPaper ? chrome.opacity(0.8) : .white.opacity(0.48)).padding(.trailing, 4) }
                        if let draftSession { DraftStatusView(session: draftSession, focused: focused, onModalChange: { statusPopoverOpen = $0 }).padding(.trailing, 4) }
                    }.padding(24)
                    ZStack(alignment: .topLeading) {
                        if buffer.text.isEmpty {
                            VText("Начните здесь").foregroundStyle(letterAppearance?.ink().color ?? (theme == .classic ? Color(white: 0.62) : theme.palette.text.opacity(0.8))).padding(.top, 8).padding(.leading, 5).allowsHitTesting(false)
                        }
                        NativeWritingEditor(buffer: buffer, theme: theme, enabled: !(studio || previewStudio || libraryPresented || previewLibrary) && (draftSession?.canEdit ?? true), sound: sound, letterAppearance: letterAppearance, typingSettings: appearance.atmosphere, onEscape: { handleEscape() }) { update in
                            guard update.documentID == buffer.documentID else { return }
                            typingFeedback.handle(update, settings: appearance.atmosphere, reduceMotion: reduceMotion, enabled: !(studio || previewStudio || libraryPresented || previewLibrary))
                            let duration = carriageMotion.duration(for: update, reduceMotion: reduceMotion)
                            guard abs(caretX - update.position.x) > 0.1 else { return }
                            var transaction = Transaction(animation: duration > 0 ? .easeOut(duration: duration) : nil)
                            transaction.disablesAnimations = duration == 0
                            withTransaction(transaction) { caretX = update.position.x }
                        }
                    }.font(.system(size: 18, design: .monospaced))
                        .frame(width: max(220, geo.size.width - editorOriginX - 45), height: layout.editorHeight)
                        .offset(x: editorOriginX, y: layout.inputY)
                    if showMachine {
                        ResponsiveMechanism(feedback: typingFeedback, settings: appearance.atmosphere, carriageX: carriageX, reduceMotion: reduceMotion,
                                            model:appearance.carriage.selected,lightColor:appearance.editorLighting.color,lightEnabled:previewLight ?? nightlight,
                                            interactive:!(studio || previewStudio || libraryPresented || previewLibrary),toggleLight:{ nightlight.toggle() })
                            .position(x: geo.size.width / 2, y: layout.railY)
                    }
                }.clipped().allowsHitTesting(!(studio || previewStudio || libraryPresented || previewLibrary)).accessibilityHidden(studio || previewStudio || libraryPresented || previewLibrary)
                if (libraryPresented || previewLibrary), let library {
                    Color.black.opacity(0.32).contentShape(Rectangle()).onTapGesture { setLibrary(false) }.vAccessibilityLabel("Закрыть Ящик")
                    LibraryPanelView(library: library, initialQuery: libraryQuery, initialLocation: libraryLocation, searchController: librarySearch) { setLibrary(false) }
                        .frame(width: min(430, geo.size.width - 40), height: geo.size.height)
                        .shadow(color: .black.opacity(0.25), radius: 20, x: 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
                }
                if studio || previewStudio {
                    Color.black.opacity(0.32).contentShape(Rectangle()).onTapGesture { setStudio(false) }.vAccessibilityLabel("Закрыть Studio")
                    StudioPanelView(appearance: appearance, sound: sound, library: library, nightlight: previewLight.map { Binding.constant($0) } ?? $nightlight, showMachine: $showMachine, initialSearch: studioSearch, letterAppearance: $buffer.letterAppearance) { setStudio(false) }
                        .frame(width: layout.panelWidth)
                        .shadow(color: .black.opacity(0.25), radius: 20, x: -8)
                        .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
        }.environment(\.platenTheme, appearance.theme)
            .preferredColorScheme(appearance.theme == .classic ? .light : .dark)
            .alert(Localizer.text(exportFailed ? "Не удалось выполнить действие" : "Файл сохранён",language:language), isPresented: Binding(get: { exportNotice != nil }, set: { if !$0 { exportNotice = nil } })) {
                Button(v:"OK") { exportNotice = nil; buffer.requestFocus() }
            } message: { VText(value:exportNotice ?? "") }
            .background(DecorationWindowActivity(active: $audioWindowActive).frame(width:0,height:0))
            .onAppear { sound?.setAtmosphere(appearance.atmosphere, client: atmosphereClient, active: audioWindowActive) }
            .onChange(of: audioWindowActive) { active in sound?.setAtmosphere(appearance.atmosphere, client: atmosphereClient, active: active) }
            .onChange(of: appearance.atmosphere) { _ in
                typingFeedback.stop()
                sound?.setAtmosphere(appearance.atmosphere, client: atmosphereClient, active: audioWindowActive)
            }
            .onChange(of: appearance.atmosphere.focusMode) { _ in
                if !(studio || previewStudio || libraryPresented || previewLibrary) { buffer.requestFocus() }
            }
            .onChange(of: reduceMotion) { _ in typingFeedback.stop() }
            .onDisappear { typingFeedback.stop(); sound?.removeAtmosphereClient(atmosphereClient) }
            .onExitCommand { _ = handleEscape() }
            .onChange(of: library?.activeDocumentID) { _ in
                if libraryPresented { setLibrary(false) }
            }
    }
    private func handleEscape() -> Bool {
        guard !buffer.blocksFocusEscape else { return false }
        let systemModal = NSApp.modalWindow != nil || NSApp.keyWindow?.attachedSheet != nil || NSApp.keyWindow?.sheetParent != nil || NSApp.mainWindow?.attachedSheet != nil
        let action = FocusPresentation.escape(studio:studio || previewStudio, library:libraryPresented || previewLibrary, focused:appearance.atmosphere.focusMode, modal:systemModal || exporting || sharing.busy || exportNotice != nil || statusPopoverOpen)
        switch action {
        case .studio: setStudio(false)
        case .library: setLibrary(false)
        case .focus: appearance.atmosphere.focusMode = false; buffer.requestFocus()
        case .none: break
        }
        return action != .none
    }
    private func letterSnapshot() -> LetterExportSnapshot {
        buffer.commitNativeEditing()
        return LetterExportSnapshot(text:buffer.text,appearance:buffer.letterAppearance,theme:appearance.theme,title:library?.archive?.activeDocument?.title ?? "Письмо")
    }
    private func copyLetterText() {
        do { try LetterClipboard.copy(letterSnapshot().text); buffer.requestFocus() }
        catch { exportFailed = true; exportNotice = error.localizedDescription }
    }
    private func shareLetter(_ format: LetterExportFormat, from anchor: NSView) {
        guard !exporting else { return }
        sharing.share(snapshot:letterSnapshot(),format:format,from:anchor) { error in
            exportFailed = true; exportNotice = error.localizedDescription
        }
    }
    private func exportLetter(_ format: LetterExportFormat) {
        guard !exporting && !sharing.busy else { return }
        let snapshot = letterSnapshot()
        let title = snapshot.title
        let protectedSource = try? library?.repository.fileURL
        exporting = true
        Task { @MainActor in
            defer { exporting = false }
            do {
                let layout = format == .txt ? nil : try LetterExportLayout(snapshot: snapshot)
                guard let url = await LetterExporter.chooseDestination(format: format, title: title, pages: layout?.pageCount ?? 1) else { buffer.requestFocus(); return }
                try await LetterExporter.write(snapshot: snapshot, format: format, to: url, layout: layout, protectedSource: protectedSource)
                exportFailed = false
                exportNotice = "Сохранено: \(url.path)"
            } catch {
                exportFailed = true
                exportNotice = error.localizedDescription
            }
        }
    }
    private func setLibrary(_ value: Bool) {
        withAnimation(.easeInOut(duration: reduceMotion ? 0.1 : 0.3)) { libraryPresented = value; if value { studio = false } }
        if !value { buffer.requestFocus() }
    }
    private func setStudio(_ value: Bool) {
        if value { libraryPresented = false }
        withAnimation(.easeInOut(duration: reduceMotion ? 0.1 : 0.3)) { studio = value }
        if !value { studioFocused = false; buffer.requestFocus() }
    }
}

final class LaunchSession: ObservableObject { @Published var finished = false }
struct RootView: View {
    @EnvironmentObject var session: LaunchSession
    @EnvironmentObject var appearance: ThemeStore
    @EnvironmentObject var draft: DraftSession
    var library: LibrarySession? = nil
    var sound: TypewriterSoundController? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            if session.finished {
                if let library { LibraryEditorContent(library: library, appearance: appearance, sound: sound) }
                else { EditorView(appearance: appearance, buffer: draft.buffer, draftSession: draft, sound: sound) }
            }
            else { LaunchSplashView { withAnimation(.easeOut(duration: reduceMotion ? 0.1 : 0.4)) { session.finished = true } } }
        }.frame(minWidth: 620, minHeight: 540).environment(\.platenTheme, appearance.theme)
            .background(DraftWindowBridge(session: draft).frame(width: 0, height: 0))
    }
}

private struct LibraryEditorContent: View {
    @ObservedObject var library: LibrarySession
    let appearance: ThemeStore
    var sound: TypewriterSoundController?
    var body: some View {
        EditorView(appearance: appearance, buffer: library.draft.buffer, draftSession: library.draft, library: library, sound: sound).id(library.restorationID)
    }
}

@main struct PlatenMacApp: App {
    @NSApplicationDelegateAdaptor(DraftAppDelegate.self) private var appDelegate
    @AppStorage("nightlight") private var nightlight = true
    @StateObject private var languages = LanguageStore.shared
    @StateObject private var sound = TypewriterSoundController.production()
    @StateObject private var library: LibrarySession
    @StateObject private var session = LaunchSession()
    @StateObject private var appearance = ThemeStore()
    init() {
        let rendering = CommandLine.arguments.contains("--render") || CommandLine.arguments.contains("--render-sounds") || CommandLine.arguments.contains("--export-samples") || CommandLine.arguments.contains("--render-atmosphere") || CommandLine.arguments.contains("--render-typing-effects") || CommandLine.arguments.contains("--render-focus") || CommandLine.arguments.contains("--render-library-search") || CommandLine.arguments.contains("--render-library-management") || CommandLine.arguments.contains("--render-backup") || CommandLine.arguments.contains("--render-branding") || CommandLine.arguments.contains("--render-carriages") || CommandLine.arguments.contains("--render-studio-redesign") || CommandLine.arguments.contains("--render-localization") || CommandLine.arguments.contains("--render-carriage-gallery") || CommandLine.arguments.contains("--render-sound-redesign") || CommandLine.arguments.contains("--render-erika") || CommandLine.arguments.contains("--render-mechanical-carriages") || CommandLine.arguments.contains("--render-appstore") || CommandLine.arguments.contains("--render-about-access")
        let renderBootstrap = rendering ? URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("work/render-app-\(UUID().uuidString)") : nil
        if let renderBootstrap { _library = StateObject(wrappedValue: LibrarySession(repository: LibraryRepository(directory: renderBootstrap))) }
        else { _library = StateObject(wrappedValue: LibrarySession.production()) }
        if rendering {
            let proofAppearance = ThemeStore(defaults: MemoryAppearancePreferences())
            _appearance = StateObject(wrappedValue: proofAppearance)
            _sound = StateObject(wrappedValue: TypewriterSoundController(preferences: MemoryAppearancePreferences(), output: SilentTypewriterOutput()))
            Task { @MainActor in
                let destination = CommandLine.arguments.last!
                if CommandLine.arguments.contains("--render-about-access") {
                    do { try await AboutAccessProof.write(to:URL(fileURLWithPath:destination)) }
                    catch { fputs("About access proof failed: \(error)\n",stderr); exit(1) }
                    if let renderBootstrap { try? FileManager.default.removeItem(at:renderBootstrap) }
                    exit(0)
                }
                if CommandLine.arguments.contains("--render-appstore") {
                    do { try await AppStoreProof.write(to:URL(fileURLWithPath:destination)) }
                    catch { fputs("App Store preview failed: \(error)\n",stderr); exit(1) }
                    if let renderBootstrap { try? FileManager.default.removeItem(at:renderBootstrap) }
                    exit(0)
                }
                if CommandLine.arguments.contains("--render-mechanical-carriages") {
                    do { try await MechanicalCarriageProof.write(to:URL(fileURLWithPath:destination)) }
                    catch { fputs("Mechanical capture failed: \(error)\n",stderr); exit(1) }
                    if let renderBootstrap { try? FileManager.default.removeItem(at:renderBootstrap) }
                    exit(0)
                }
                if CommandLine.arguments.contains("--render-erika") {
                    do { try await SoundRedesignProof.write(to:URL(fileURLWithPath:destination),profile:.erika) }
                    catch { fputs("Erika render failed: \(error)\n",stderr); exit(1) }
                    if let renderBootstrap { try? FileManager.default.removeItem(at:renderBootstrap) }
                    exit(0)
                }
                if CommandLine.arguments.contains("--render-sound-redesign") {
                    do { try await SoundRedesignProof.write(to:URL(fileURLWithPath:destination)) }
                    catch { fputs("Sound render failed: \(error)\n",stderr); exit(1) }
                    if let renderBootstrap { try? FileManager.default.removeItem(at:renderBootstrap) }
                    exit(0)
                }
                if CommandLine.arguments.contains("--render-carriage-gallery") {
                    do { try await CarriageGalleryProof.write(to:URL(fileURLWithPath:destination)) }
                    catch { fputs("Gallery render failed: \(error)\n",stderr); exit(1) }
                    if let renderBootstrap { try? FileManager.default.removeItem(at:renderBootstrap) }
                    exit(0)
                }
                if CommandLine.arguments.contains("--render-localization") {
                    do { try await LocalizationProof.write(to:URL(fileURLWithPath:destination)) }
                    catch { fputs("Localization render failed: \(error)\n",stderr); exit(1) }
                    if let renderBootstrap { try? FileManager.default.removeItem(at:renderBootstrap) }
                    exit(0)
                }
                if CommandLine.arguments.contains("--render-studio-redesign") {
                    do { try await StudioRedesignProof.write(to:URL(fileURLWithPath:destination)) }
                    catch { fputs("Studio render failed: \(error)\n",stderr); exit(1) }
                    if let renderBootstrap { try? FileManager.default.removeItem(at:renderBootstrap) }
                    exit(0)
                }
                if CommandLine.arguments.contains("--render-carriages") {
                    do { try await CarriageProof.write(to:URL(fileURLWithPath:destination)) }
                    catch { fputs("Carriage render failed: \(error)\n",stderr); exit(1) }
                    if let renderBootstrap { try? FileManager.default.removeItem(at:renderBootstrap) }
                    exit(0)
                }
                if CommandLine.arguments.contains("--render-branding") {
                    do { try await BrandingProof.write(to:URL(fileURLWithPath:destination)) }
                    catch { fputs("Branding render failed: \(error)\n",stderr); exit(1) }
                    if let renderBootstrap { try? FileManager.default.removeItem(at:renderBootstrap) }
                    exit(0)
                }
                if CommandLine.arguments.contains("--export-samples") {
                    do {
                        let directory = URL(fileURLWithPath: destination)
                        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                        let style = LetterAppearance(paperStyle: .parchment, inkColor: .wine, inkIntensity: 0.9, agingIntensity: 0.5, frameStyle: .roses)
                        let text = "Дорогой друг,\n\nЭто письмо создано в Vespera. Оно хранит тепло слов и тишину рабочего стола.\n\nA letter to remember. Russian and English, Unicode: 🌹 е\u{301} 日本語.\n\nС теплом,\nVespera"
                        let short = LetterExportSnapshot(text: text, appearance: style, theme: .gothicRomance, title: "Письмо")
                        for format in LetterExportFormat.allCases {
                            try await LetterExporter.write(snapshot: short, format: format, to: directory.appendingPathComponent("letter.\(format.rawValue)"))
                        }
                        let longText = (1...45).map { "Письмо, абзац \($0). Дорогой друг, эти строки продолжаются на следующей странице. A letter to remember: words, paper and quiet evenings.\n\n" }.joined() + "КОНЕЦ ПИСЬМА / END OF LETTER"
                        let long = LetterExportSnapshot(text: longText, appearance: style, theme: .gothicRomance, title: "Длинное письмо")
                        try await LetterExporter.write(snapshot: long, format: .pdf, to: directory.appendingPathComponent("long-letter.pdf"))
                        try await LetterExporter.write(snapshot: long, format: .png, to: directory.appendingPathComponent("long-letter-pages"))
                    } catch { fputs("Export samples failed: \(error)\n", stderr); exit(1) }
                    if let renderBootstrap { try? FileManager.default.removeItem(at: renderBootstrap) }
                    exit(0)
                }
                if CommandLine.arguments.contains("--render-sounds") {
                    for profile in TypewriterProfile.allCases where profile != .erika {
                        let samples = TypewriterSynthesis.demo(profile: profile)
                        try! TypewriterSynthesis.waveData(samples).write(to: URL(fileURLWithPath: destination).appendingPathComponent("\(profile.rawValue)-typewriter.wav"), options: .atomic)
                    }
                    if let renderBootstrap { try? FileManager.default.removeItem(at: renderBootstrap) }
                    exit(0)
                }
                let previewSound = TypewriterSoundController(preferences: MemoryAppearancePreferences(), output: SilentTypewriterOutput())
                var views: [(String, AnyView)] = []
                for theme in Theme.allCases {
                    for small in [false, true] {
                        for studio in [false, true] {
                            let defaults = MemoryAppearancePreferences()
                            let store = ThemeStore(defaults: defaults)
                            store.theme = theme
                            let name = "\(theme.rawValue)-\(studio ? "studio" : "editor")\(small ? "-small" : "")"
                            views.append((name, AnyView(EditorView(previewStudio: studio, previewLight: true, appearance: store, sound: previewSound))))
                        }
                    }
                }
                var renderDirectories: [URL] = renderBootstrap.map { [$0] } ?? []
                for small in [false, true] {
                    let text = "Дорогой друг,\nСегодня слова находят свой свет. The story continues."
                    let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("work/render-draft-\(UUID().uuidString)")
                    renderDirectories.append(directory)
                    let store = AtomicDraftStore(directory: directory)
                    let now = Date()
                    do {
                        try store.save(DraftRecord(id: UUID(), createdAt: now, modifiedAt: now, text: text, selectionLocation: (text as NSString).length, selectionLength: 0))
                    } catch { fatalError("Render fixture failed: \(error)") }
                    let draft = DraftSession(store: store)
                    let appearance = ThemeStore(defaults: MemoryAppearancePreferences())
                    views.append(("writing-sample\(small ? "-small" : "")", AnyView(EditorView(previewLight: true, appearance: appearance, buffer: draft.buffer, draftSession: draft))))
                }
                for theme in Theme.allCases {
                    for small in [false, true] {
                        let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("work/render-library-\(UUID().uuidString)")
                        renderDirectories.append(directory)
                        let library = LibrarySession(repository: LibraryRepository(directory: directory))
                        let first = library.activeDocumentID!
                        library.draft.buffer.text = "Дорогой друг,\nСегодня слова находят свой свет. The story continues."
                        library.draft.buffer.selection = NSRange(location: (library.draft.buffer.text as NSString).length, length: 0)
                        guard library.renameDocument(first, to: "Письмо в полночь"), library.createFolder(named: "Личные письма"), let folder = library.folders.first,
                              library.moveDocument(first, to: folder.id), library.createDocument() else { fatalError("Library render fixture failed") }
                        library.draft.buffer.text = "Несколько мыслей на полях старой книги."
                        guard library.renameDocument(library.activeDocumentID!, to: "Заметки на полях"), library.createDocument(), library.openDocument(first) else { fatalError("Library render fixture failed") }
                        let appearance = ThemeStore(defaults: MemoryAppearancePreferences())
                        appearance.theme = theme
                        views.append(("library-\(theme.rawValue)\(small ? "-small" : "")", AnyView(EditorView(previewLight: true, appearance: appearance, buffer: library.draft.buffer, draftSession: library.draft, library: library, previewLibrary: true))))
                        views.append(("library-editor-\(theme.rawValue)\(small ? "-small" : "")", AnyView(EditorView(previewLight: true, appearance: appearance, buffer: library.draft.buffer, draftSession: library.draft, library: library))))
                        guard library.createFolder(named: "Вложенные", in: folder.id), let child = library.folders.first(where: { $0.parentID == folder.id }), library.moveDocument(first, to: child.id) else { fatalError("Nested search fixture failed") }
                        for variant in ["content", "empty"] {
                            let search = LibrarySearchController(preferences: MemoryAppearancePreferences())
                            search.sort = .alphabetical
                            views.append(("search-\(variant)-\(theme.rawValue)\(small ? "-small" : "")", AnyView(EditorView(previewLight:true,appearance:appearance,buffer:library.draft.buffer,draftSession:library.draft,library:library,previewLibrary:true,libraryQuery:variant == "content" ? "story" : "несуществующее слово",libraryLocation:.folder(folder.id),librarySearch:search))))
                        }
                    }
                }
                for small in [false, true] {
                    for variant in ["warm", "burgundy", "off", "fixed"] {
                        let appearance = ThemeStore(defaults: MemoryAppearancePreferences())
                        var lighting = appearance.lighting
                        lighting.color = variant == "warm" ? .warm : variant == "burgundy" ? .burgundy : .red
                        lighting.followsCarriage = variant != "fixed"
                        appearance.lighting = lighting
                        let sample = EditorBuffer(text: "Дорогой друг,\nСегодня слова находят свой свет. The story continues.")
                        sample.selection = NSRange(location: (sample.text as NSString).length, length: 0)
                        views.append(("nightlight-\(variant)\(small ? "-small" : "")", AnyView(EditorView(previewLight: variant != "off", appearance: appearance, buffer: sample))))
                    }
                }
                for theme in Theme.allCases {
                    for small in [false, true] {
                        for variant in ["all", "off", "studio"] {
                            let appearance = ThemeStore(defaults: MemoryAppearancePreferences())
                            appearance.theme = theme
                            for decoration in Decoration.available { appearance.setDecoration(decoration, enabled: true) }
                            if variant == "off" { var selection = appearance.decorationSelection; selection.enabled = false; appearance.decorationSelection = selection }
                            let sample = EditorBuffer(text: "Дорогой друг,\nСегодня слова находят свой свет. The story continues.")
                            sample.selection = NSRange(location: (sample.text as NSString).length, length: 0)
                            views.append(("decorations-\(variant)-\(theme.rawValue)\(small ? "-small" : "")", AnyView(EditorView(previewStudio: variant == "studio", previewLight: true, appearance: appearance, buffer: sample, sound: previewSound, studioSearch: variant == "studio" ? "украшения" : ""))))
                        }
                    }
                }
                for small in [false, true] {
                    for paper in PaperStyle.allCases {
                        let store = ThemeStore(defaults: MemoryAppearancePreferences())
                        let settings = LetterAppearance(paperStyle: paper, inkColor: paper.dark ? .gold : .wine, inkIntensity: 0.8, agingIntensity: 0.6)
                        let sample = EditorBuffer(text: "Дорогой друг, это письмо хранит тепло слов. A letter to remember. 🌹")
                        views.append(("paper-\(paper.rawValue)\(small ? "-small" : "")", AnyView(EditorView(previewLight: true, appearance: store, buffer: sample, letterAppearance: settings))))
                    }
                    views.append(("paper-studio\(small ? "-small" : "")", AnyView(EditorView(previewStudio: true, previewLight: true, appearance: ThemeStore(defaults: MemoryAppearancePreferences()), studioSearch: "Бумага и чернила", letterAppearance: LetterAppearance(paperStyle: .parchment, inkColor: .wine, frameStyle: .victorian)))))
                }
                for small in [false, true] {
                    for frame in FrameStyle.allCases {
                        let settings = LetterAppearance(paperStyle: .parchment, inkColor: .wine, frameStyle: frame)
                        views.append(("frame-\(frame.rawValue)\(small ? "-small" : "")", AnyView(EditorView(previewLight: true, appearance: ThemeStore(defaults: MemoryAppearancePreferences()), buffer: EditorBuffer(text: "Письмо в рамке. A letter to remember. 🌹"), letterAppearance: settings))))
                    }
                }
                for small in [false, true] {
                    for mode in DecorationMovement.allCases {
                        let store = ThemeStore(defaults: MemoryAppearancePreferences())
                        store.atmosphere.movement = mode
                        views.append(("atmosphere-\(mode.rawValue)\(small ? "-small" : "")", AnyView(EditorView(previewLight: true, appearance: store, buffer: EditorBuffer(text: "Письмо остаётся неподвижным. A quiet evening."), decorationPreviewTime: mode == .minimal ? 72.5 : 46.5))))
                    }
                    let store = ThemeStore(defaults: MemoryAppearancePreferences())
                    store.atmosphere.movement = .normal
                    views.append(("atmosphere-studio\(small ? "-small" : "")", AnyView(EditorView(previewStudio: true, previewLight: true, appearance: store, studioSearch: "Атмосфера", decorationPreviewTime: 46.5))))
                    views.append(("atmosphere-reduced\(small ? "-small" : "")", AnyView(EditorView(previewLight: true, appearance: store, decorationPreviewTime: 46.5).environment(\.decorationReduceMotionForProof, true))))
                }
                for small in [false, true] {
                    for focused in [false, true] {
                        let store = ThemeStore(defaults: MemoryAppearancePreferences())
                        store.atmosphere.focusMode = focused
                        views.append(("focus-\(focused ? "on" : "off")\(small ? "-small" : "")", AnyView(EditorView(previewLight:true,appearance:store,buffer:EditorBuffer(text:"Тихий вечер. A letter without distractions.")))))
                    }
                    let store = ThemeStore(defaults: MemoryAppearancePreferences())
                    store.atmosphere.focusMode = true
                    views.append(("focus-studio\(small ? "-small" : "")", AnyView(EditorView(previewStudio:true,previewLight:true,appearance:store,sound:previewSound,studioSearch:"фокус"))))
                }
                if CommandLine.arguments.contains("--render-library-management") {
                    let proof = LibraryManagementProof.views()
                    views += proof.0
                    renderDirectories += proof.1
                }
                if CommandLine.arguments.contains("--render-backup") {
                    for theme in Theme.allCases {
                        for small in [false,true] {
                            let directory = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("work/backup-proof-\(UUID().uuidString)")
                            renderDirectories.append(directory)
                            let library = LibrarySession(repository:LibraryRepository(directory:directory))
                            let store = ThemeStore(defaults:MemoryAppearancePreferences()); store.theme = theme
                            views.append(("backup-\(theme.rawValue)\(small ? "-small" : "")",AnyView(EditorView(previewStudio:true,previewLight:true,appearance:store,buffer:library.draft.buffer,draftSession:library.draft,library:library,studioSearch:"Резервная копия"))))
                        }
                    }
                }
                for (name, view) in views {
                    if CommandLine.arguments.contains("--render-backup") && !name.hasPrefix("backup-") { continue }
                    if CommandLine.arguments.contains("--render-library-management") && !name.hasPrefix("management-") { continue }
                    if CommandLine.arguments.contains("--render-library-search") && !name.hasPrefix("search-") { continue }
                    if CommandLine.arguments.contains("--render-focus") && !name.hasPrefix("focus-") { continue }
                    if CommandLine.arguments.contains("--render-typing-effects") && !["atmosphere-studio", "atmosphere-studio-small", "gothicRomance-editor", "gothicRomance-editor-small"].contains(name) { continue }
                    if CommandLine.arguments.contains("--render-atmosphere") && !name.hasPrefix("atmosphere-") { continue }
                    let size = name.hasSuffix("small") ? CGSize(width: 680, height: 620) : CGSize(width: 1280, height: 900)
                    let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
                    hosting.frame = NSRect(origin: .zero, size: size)
                    let window = NSWindow(contentRect: hosting.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                    window.contentView = hosting
                    hosting.layoutSubtreeIfNeeded()
                    try? await Task.sleep(for: .milliseconds(300))
                    if let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
                        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
                        try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: destination).appendingPathComponent(name + ".png"))
                    }
                    window.contentView = nil
                }
                if CommandLine.arguments.contains("--render-focus") {
                    do { try await FocusProof.write(to: URL(fileURLWithPath: destination), readFocus: { proofAppearance.atmosphere.focusMode }) }
                    catch { fputs("Focus proof failed: \(error)\n", stderr); exit(1) }
                }
                if CommandLine.arguments.contains("--render-typing-effects") {
                    do { try await TypingEffectsProof.write(to: URL(fileURLWithPath: destination)) }
                    catch { fputs("Typing proof failed: \(error)\n", stderr); exit(1) }
                }
                if CommandLine.arguments.contains("--render-atmosphere") {
                    do { try await AtmosphereProof.write(to: URL(fileURLWithPath: destination)) }
                    catch { fputs("Atmosphere proof failed: \(error)\n", stderr); exit(1) }
                }
                for directory in renderDirectories { try? FileManager.default.removeItem(at: directory) }
                exit(0)
            }
        }
    }
    var body: some Scene {
        WindowGroup(AppBrand.name) { RootView(library: library, sound: sound).vesperaLocalized(store:languages).environmentObject(session).environmentObject(appearance).environmentObject(library.draft)
                .onAppear { appDelegate.session = library.draft; if !CommandLine.arguments.contains("--render") && !CommandLine.arguments.contains("--render-sounds") && !CommandLine.arguments.contains("--export-samples") && !CommandLine.arguments.contains("--render-atmosphere") && !CommandLine.arguments.contains("--render-typing-effects") && !CommandLine.arguments.contains("--render-focus") && !CommandLine.arguments.contains("--render-library-search") && !CommandLine.arguments.contains("--render-library-management") && !CommandLine.arguments.contains("--render-backup") && !CommandLine.arguments.contains("--render-branding") && !CommandLine.arguments.contains("--render-carriages") && !CommandLine.arguments.contains("--render-studio-redesign") && !CommandLine.arguments.contains("--render-localization") && !CommandLine.arguments.contains("--render-carriage-gallery") && !CommandLine.arguments.contains("--render-sound-redesign") && !CommandLine.arguments.contains("--render-erika") && !CommandLine.arguments.contains("--render-mechanical-carriages") && !CommandLine.arguments.contains("--render-appstore") && !CommandLine.arguments.contains("--render-about-access") { sound.prepare() } } }.defaultSize(width: 1280, height: 900)
            .commands {
                CommandGroup(replacing:.appInfo) {
                    Button(v:"О Vespera") { AppBrand.showAbout() }.keyboardShortcut("i",modifiers:[.command,.shift]).environment(\.vesperaLanguage,languages.language)
                }
                CommandMenu(Localizer.text("Письмо",language:languages.language)) {
                    Toggle(v:"Ночной свет",isOn:$nightlight).environment(\.vesperaLanguage,languages.language).keyboardShortcut("l",modifiers:[.command,.shift])
                    Toggle(v:"Focus Mode", isOn: Binding(get: { appearance.atmosphere.focusMode }, set: { appearance.atmosphere.focusMode = $0 })).environment(\.vesperaLanguage,languages.language)
                        .keyboardShortcut("f", modifiers: [.command, .shift])
                }
                CommandMenu(Localizer.text("Звук",language:languages.language)) {
                    Button(value:Localizer.text(sound.settings.enabled ? "Выключить все звуки" : "Включить звуки",language:languages.language)) { sound.toggleMute() }.keyboardShortcut("m", modifiers: [.command, .shift])
                }
                CommandGroup(replacing: .newItem) {
                    Button(v:"Новый лист") { library.createDocument() }.environment(\.vesperaLanguage,languages.language).keyboardShortcut("n", modifiers: .command).disabled(!library.canManage)
                }
                CommandGroup(replacing: .undoRedo) {
                    Button(v:"Отменить") { NSApp.sendAction(#selector(WritingTextView.undo(_:)), to: nil, from: nil) }.environment(\.vesperaLanguage,languages.language).keyboardShortcut("z", modifiers: .command)
                    Button(v:"Повторить") { NSApp.sendAction(#selector(WritingTextView.redo(_:)), to: nil, from: nil) }.environment(\.vesperaLanguage,languages.language).keyboardShortcut("z", modifiers: [.command, .shift])
                }
            }
    }
}
