import SwiftUI
import AppKit

enum CarriageModel: String, CaseIterable, Codable, Identifiable {
    case cat, devil
    var id: String { rawValue }
    var title: String { self == .cat ? "Кошечка" : "Дьяволица" }
    var defaultColor: LightColor { self == .cat ? .amber : .deepRed }
    init(from decoder: Decoder) throws {
        self = Self(rawValue:(try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .cat
    }
}
struct CarriagePreferences: Codable, Equatable {
    static let storageKey = "PlatenMac.carriage.v1"
    var selected: CarriageModel = .cat
    var colors: [String: LightColor] = [:]
    var color: LightColor { colors[selected.rawValue] ?? selected.defaultColor }
    init() {}
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy:CodingKeys.self)
        selected = (try? values.decode(CarriageModel.self,forKey:.selected)) ?? .cat
        let raw = (try? values.decode([String:String].self,forKey:.colors)) ?? [:]
        colors = raw.compactMapValues(LightColor.init(rawValue:))
    }
}

/// Unit-space outline shared by rendering, pointer hit testing and accessibility.
struct CarriageSilhouette: Shape {
    let model: CarriageModel
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to:CGPoint(x:0,y:57))
        path.addCurve(to:CGPoint(x:18,y:38),control1:CGPoint(x:0,y:48),control2:CGPoint(x:7,y:41))
        if model == .cat {
            path.addLine(to:CGPoint(x:20,y:4)); path.addLine(to:CGPoint(x:47,y:30))
            path.addCurve(to:CGPoint(x:99,y:30),control1:CGPoint(x:63,y:26),control2:CGPoint(x:83,y:26))
            path.addLine(to:CGPoint(x:126,y:4)); path.addLine(to:CGPoint(x:129,y:39))
        } else {
            path.addCurve(to:CGPoint(x:16,y:1),control1:CGPoint(x:10,y:27),control2:CGPoint(x:8,y:10))
            path.addCurve(to:CGPoint(x:39,y:31),control1:CGPoint(x:15,y:17),control2:CGPoint(x:37,y:13))
            path.addCurve(to:CGPoint(x:107,y:31),control1:CGPoint(x:62,y:26),control2:CGPoint(x:84,y:26))
            path.addCurve(to:CGPoint(x:130,y:1),control1:CGPoint(x:109,y:13),control2:CGPoint(x:131,y:17))
            path.addCurve(to:CGPoint(x:128,y:39),control1:CGPoint(x:138,y:10),control2:CGPoint(x:136,y:27))
        }
        path.addCurve(to:CGPoint(x:146,y:57),control1:CGPoint(x:139,y:43),control2:CGPoint(x:146,y:49))
        path.addCurve(to:CGPoint(x:73,y:86),control1:CGPoint(x:146,y:75),control2:CGPoint(x:113,y:86))
        path.addCurve(to:CGPoint(x:0,y:57),control1:CGPoint(x:33,y:86),control2:CGPoint(x:0,y:75))
        path.closeSubpath()
        return path.applying(CGAffineTransform(scaleX:rect.width/146,y:rect.height/86).concatenating(CGAffineTransform(translationX:rect.minX,y:rect.minY)))
    }
}
struct CarriageBody: View {
    let model: CarriageModel
    var enabled = true
    var color: LightColor = .amber
    var response: Double = 0
    var glow: Double = 0
    var reduceMotion = false
    private var lamp: Color { let rgb = color.rgb; return Color(red:rgb.0,green:rgb.1,blue:rgb.2) }
    var body: some View {
        ZStack(alignment:.topLeading) {
            CarriageSilhouette(model:model)
                .fill(LinearGradient(colors:model == .cat ? [Color(hex:0x38393C),Color(hex:0x0C0D10),Color(hex:0x202125)] : [Color(hex:0x632333),Color(hex:0x220A14),Color(hex:0x43141E)],startPoint:.topLeading,endPoint:.bottomTrailing))
                .overlay(CarriageSilhouette(model:model).stroke(Color(hex:0xB59A79).opacity(0.35),lineWidth:0.7))
                .shadow(color:.black.opacity(0.6),radius:5,y:4)
            Ellipse().fill(LinearGradient(colors:[.white.opacity(0.09),.clear],startPoint:.top,endPoint:.bottom))
                .frame(width:116,height:26).offset(x:15,y:33)
            HStack(spacing:9) {
                Circle().fill(enabled ? lamp : lamp.opacity(0.20))
                    .shadow(color:lamp.opacity(enabled ? 0.7+glow*0.3 : 0),radius:enabled ? 5 : 0)
                Circle().fill(model == .cat ? Color(hex:0xE7AC75).opacity(0.65) : Color(hex:0xA82A43))
                Circle().fill(Color(hex:0x170C10)).overlay(Circle().stroke(.white.opacity(0.12),lineWidth:0.5))
            }.frame(width:45,height:7).offset(x:23,y:53)
                .animation(reduceMotion ? nil : .easeOut(duration:0.18),value:enabled)
        }.frame(width:146,height:86)
            .scaleEffect(x:1,y:1-response*0.014).offset(y:response*0.6)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Mouse activation deliberately does not call super or change first responder.
final class CarriageToggleControl: NSControl {
    var model: CarriageModel = .cat
    var toggle: (() -> Void)?
    var interactionAllowed = true
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { isEnabled && interactionAllowed }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, isEnabled, interactionAllowed else { return nil }
        let local = convert(point,from:superview)
        return CarriageSilhouette(model:model).path(in:bounds).contains(local) ? self : nil
    }
    override func mouseDown(with event: NSEvent) { if isEnabled && interactionAllowed { toggle?() } }
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func keyDown(with event: NSEvent) {
        if isEnabled, interactionAllowed, event.modifierFlags.intersection([.command,.control,.option]).isEmpty,
           [UInt16(49),36,76].contains(event.keyCode) { toggle?() }
        else { super.keyDown(with:event) }
    }
    override func accessibilityPerformPress() -> Bool { guard isEnabled, interactionAllowed else { return false }; toggle?(); return true }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.addPath(CarriageSilhouette(model:model).path(in:bounds).cgPath); context.fillPath()
    }
}
struct CarriageToggleTarget: NSViewRepresentable {
    @Environment(\.vesperaLanguage) private var language
    let model: CarriageModel
    let enabled: Bool
    let interactive: Bool
    var toggle: () -> Void
    func makeNSView(context: Context) -> CarriageToggleControl {
        let view = CarriageToggleControl()
        view.setAccessibilityRole(.button)
        view.focusRingType = .exterior
        return view
    }
    func updateNSView(_ view: CarriageToggleControl, context: Context) {
        view.model = model; view.toggle = toggle; view.interactionAllowed = interactive; view.isEnabled = interactive
        view.setAccessibilityLabel(Localizer.text(model.title,language:language)+". "+Localizer.text("Ночной свет",language:language))
        view.setAccessibilityValue(Localizer.text(enabled ? "Включён" : "Выключен",language:language))
        view.toolTip = Localizer.text("Ночной свет: клик или Cmd+Shift+L. С клавиатуры: Space или Enter.",language:language)
    }
}

/// Presentation data for the approved two-model gallery; no new persisted fields.
struct CarriageGalleryItem: Identifiable {
    let model: CarriageModel
    let color: LightColor
    let selected: Bool
    var id: String { model.rawValue }
    static func items(for preferences: CarriagePreferences) -> [Self] {
        CarriageModel.allCases.map { model in
            Self(model:model,color:preferences.colors[model.rawValue] ?? model.defaultColor,selected:preferences.selected == model)
        }
    }
}

struct CarriageControls: View {
    @ObservedObject var store: ThemeStore
    @Environment(\.platenTheme) private var theme
    static func matches(_ query: String) -> Bool {
        query.isEmpty || "Каретка Кошечка Дьяволица ушки рожки рельс".localizedCaseInsensitiveContains(query)
    }
    var body: some View {
        LazyVGrid(columns:[GridItem(.flexible(minimum:146)),GridItem(.flexible(minimum:146))],spacing:10) {
            ForEach(CarriageGalleryItem.items(for:store.carriage)) { item in
                Button { store.selectCarriage(item.model) } label: {
                    VStack(spacing:6) {
                        CarriageBody(model:item.model,color:item.color,reduceMotion:true).scaleEffect(0.65).frame(height:60)
                        VText(value:item.model.title).font(.system(size:12,design:.monospaced))
                    }.frame(maxWidth:.infinity).padding(.vertical,9)
                        .background(theme.palette.bronze.opacity(item.selected ? 0.20 : 0.06),in:RoundedRectangle(cornerRadius:8))
                        .overlay(RoundedRectangle(cornerRadius:8).stroke(theme.palette.bronze.opacity(item.selected ? 0.65 : 0.12),lineWidth:0.7))
                        .overlay(alignment:.topTrailing) {
                            if item.selected { Image(systemName:"checkmark.circle.fill").font(.system(size:12)).foregroundStyle(theme.palette.bronze).padding(6).accessibilityHidden(true) }
                        }
                        .contentShape(RoundedRectangle(cornerRadius:8))
                }.buttonStyle(.plain)
                    .vAccessibilityLabel(value:item.model.title)
                    .vAccessibilityValue(value:item.selected ? "Выбрано" : "Не выбрано")
                    .accessibilityIdentifier("carriage.choice."+item.id)
                    .accessibilityAddTraits(item.selected ? .isSelected : [])
            }
        }
    }
}

@MainActor enum CarriageProof {
    static func write(to directory: URL) async throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        for model in CarriageModel.allCases {
            for size in [CGSize(width:680,height:620),CGSize(width:1280,height:900),CGSize(width:900,height:700)] {
                let store = ThemeStore(defaults:MemoryAppearancePreferences())
                store.selectCarriage(model)
                let studio = size.width == 900
                let host = NSHostingView(rootView:EditorView(previewStudio:studio,previewLight:true,appearance:store,studioSearch:studio ? "Кошечка" : "").frame(width:size.width,height:size.height))
                host.frame = NSRect(origin:.zero,size:size)
                let window = NSWindow(contentRect:host.frame,styleMask:[.borderless],backing:.buffered,defer:false)
                window.contentView = host; host.layoutSubtreeIfNeeded()
                try await Task.sleep(for:.milliseconds(300))
                guard let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds) else { throw LetterExportError.rendering }
                host.cacheDisplay(in:host.bounds,to:bitmap)
                guard let data = bitmap.representation(using:.png,properties:[:]) else { throw LetterExportError.rendering }
                try data.write(to:directory.appendingPathComponent("\(model.rawValue)-\(studio ? "studio-" : "")\(Int(size.width))x\(Int(size.height)).png"))
                window.contentView = nil
            }
        }
    }
}

@MainActor enum CarriageGalleryProof {
    static func write(to directory: URL) async throws {
        for language in AppLanguage.allCases {
            for model in CarriageModel.allCases {
                let preferences = MemoryAppearancePreferences()
                let store = ThemeStore(defaults:preferences); store.selectCarriage(model)
                let languages = LanguageStore(preferences:MemoryAppearancePreferences()); languages.language = language
                for size in [CGSize(width:680,height:620),CGSize(width:900,height:700),CGSize(width:1200,height:800)] {
                    let query = Localizer.text("Каретка",language:language)
                    let view = EditorView(previewStudio:true,previewLight:true,appearance:store,studioSearch:query).vesperaLocalized(store:languages)
                    try await render(AnyView(view),name:"gallery-\(model.rawValue)-\(language.rawValue)-\(Int(size.width))x\(Int(size.height))",size:size,to:directory)
                }
                let editor = EditorView(previewLight:true,appearance:store).vesperaLocalized(store:languages)
                try await render(AnyView(editor),name:"editor-\(model.rawValue)-\(language.rawValue)",size:CGSize(width:900,height:700),to:directory)
            }
        }
    }
    static func render(_ view: AnyView, name: String, size: CGSize, to directory: URL) async throws {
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
