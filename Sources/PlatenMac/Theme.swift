import SwiftUI

extension Color {
    init(hex: UInt32) { self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255) }
}

enum Decoration: String, Codable, CaseIterable {
    case roses, thorns, heart, moon, key, raven
    // Legacy identifiers remain decodable for preference migration.
    var implemented: Bool { self == .roses || self == .heart }
}

enum LightColor: String, Codable, CaseIterable {
    case warm, red, burgundy, amber, deepRed
    var title: String { switch self { case .warm: return "Тёплый"; case .red: return "Красный"; case .burgundy: return "Бордовый"; case .amber: return "Янтарный"; case .deepRed: return "Глубокий красный" } }
    var rgb: (Double, Double, Double) { switch self { case .warm: return (1, 237/255, 198/255); case .red: return (1, 0.16, 0.23); case .burgundy: return (0.65, 0.12, 0.24); case .amber: return (231/255,172/255,117/255); case .deepRed: return (168/255,42/255,67/255) } }
}

struct Lighting: Codable, Equatable {
    var color: LightColor
    var brightness: Double = 1
    var width: Double = 1
    var followsCarriage = true
    func validated() -> Lighting {
        var value = self
        value.brightness = brightness.isFinite ? min(1, max(0, brightness)) : 1
        value.width = width.isFinite ? min(1.5, max(0.55, width)) : 1
        return value
    }
}

enum Theme: String, Codable, CaseIterable, Identifiable {
    case classic, gothicRomance
    var id: String { rawValue }
    var title: String { self == .classic ? "Classic" : "Gothic Romance" }
    struct Palette {
        let surface: Color, panel: Color, text: Color, panelText: Color
        let accent: Color, bronze: Color, railReflection: Color, capsule: Color
    }
    var palette: Palette {
        switch self {
        case .classic:
            return Palette(surface: Color(red: 0.255, green: 0.255, blue: 0.235), panel: Color(red: 0.91, green: 0.885, blue: 0.81), text: Color(white: 0.83), panelText: Color(red: 0.23, green: 0.24, blue: 0.22), accent: Color(red: 0.75, green: 0.87, blue: 0.64), bronze: Color(hex: 0x918571), railReflection: Color(white: 0.17), capsule: Color(white: 0.28))
        case .gothicRomance:
            return Palette(surface: Color(hex: 0x171416), panel: Color(hex: 0x2C171F), text: Color(hex: 0xE4D5BE), panelText: Color(hex: 0xE4D5BE), accent: Color(hex: 0x921F32), bronze: Color(hex: 0xB59A79), railReflection: Color(hex: 0x43141E), capsule: Color(hex: 0x292126))
        }
    }
    var lighting: Lighting { Lighting(color: self == .classic ? .warm : .red) }
    var decorations: [Decoration] { self == .classic ? [] : [.roses] }
}

private struct ThemeKey: EnvironmentKey { static let defaultValue = Theme.gothicRomance }
extension EnvironmentValues {
    var platenTheme: Theme { get { self[ThemeKey.self] } set { self[ThemeKey.self] = newValue } }
}

protocol AppearancePreferences {
    func object(forKey key: String) -> Any?
    func data(forKey key: String) -> Data?
    func set(_ value: Any?, forKey key: String)
}
extension UserDefaults: AppearancePreferences {}
final class MemoryAppearancePreferences: AppearancePreferences {
    private var values: [String: Any] = [:]
    func object(forKey key: String) -> Any? { values[key] }
    func data(forKey key: String) -> Data? { values[key] as? Data }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
}

final class ThemeStore: ObservableObject {
    struct Saved: Codable {
        var selected: Theme = .gothicRomance
        var classic = Theme.classic.lighting
        var gothic = Theme.gothicRomance.lighting
    }
    static let storageKey = "PlatenMac.appearance.v1"
    private let defaults: AppearancePreferences
    @Published private var saved: Saved
    @Published var atmosphere: AtmosphereSettings {
        didSet { if let data = try? JSONEncoder().encode(atmosphere) { defaults.set(data, forKey: AtmosphereSettings.storageKey) } }
    }
    @Published private(set) var carriage: CarriagePreferences
    @Published private var savedDecorations: DecorationPreferences
    init(defaults: AppearancePreferences = UserDefaults.standard) {
        self.defaults = defaults
        carriage = defaults.data(forKey:CarriagePreferences.storageKey).flatMap { try? JSONDecoder().decode(CarriagePreferences.self,from:$0) } ?? CarriagePreferences()
        saved = defaults.data(forKey: Self.storageKey).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        savedDecorations = defaults.data(forKey: Self.decorationStorageKey).flatMap { try? JSONDecoder().decode(DecorationPreferences.self, from: $0) } ?? DecorationPreferences()
        atmosphere = defaults.data(forKey: AtmosphereSettings.storageKey).flatMap { try? JSONDecoder().decode(AtmosphereSettings.self, from: $0) } ?? AtmosphereSettings()
        savedDecorations.classic = savedDecorations.classic.normalized()
        savedDecorations.gothic = savedDecorations.gothic.normalized()
        saved.classic = saved.classic.validated()
        saved.gothic = saved.gothic.validated()
    }
    func reloadPreferences() {
        let restored = ThemeStore(defaults: defaults)
        saved = restored.saved
        carriage = restored.carriage
        savedDecorations = restored.savedDecorations
        atmosphere = restored.atmosphere
    }
    var editorLighting: Lighting {
        var value = lighting
        value.color = carriage.color
        return value
    }
    func selectCarriage(_ model: CarriageModel) {
        carriage.selected = model
        persistCarriage()
    }
    func setCarriageColor(_ color: LightColor) {
        carriage.colors[carriage.selected.rawValue] = color
        persistCarriage()
    }
    private func persistCarriage() {
        if let data = try? JSONEncoder().encode(carriage) { defaults.set(data,forKey:CarriagePreferences.storageKey) }
    }
    var theme: Theme {
        get { saved.selected }
        set { saved.selected = newValue; persist() }
    }
    var lighting: Lighting {
        get { theme == .classic ? saved.classic : saved.gothic }
        set {
            if theme == .classic { saved.classic = newValue.validated() } else { saved.gothic = newValue.validated() }
            persist()
        }
    }
    static let decorationStorageKey = "PlatenMac.decorations.v1"
    var decorationSelection: DecorationSelection {
        get { theme == .classic ? savedDecorations.classic : savedDecorations.gothic }
        set {
            if theme == .classic { savedDecorations.classic = newValue.normalized() }
            else { savedDecorations.gothic = newValue.normalized() }
            if let data = try? JSONEncoder().encode(savedDecorations) { defaults.set(data, forKey: Self.decorationStorageKey) }
        }
    }
    var enabledDecorations: [Decoration] {
        guard decorationSelection.enabled else { return [] }
        return Decoration.allCases.filter { $0.implemented && decorationSelection.items.contains($0.rawValue) }
    }
    func setDecoration(_ decoration: Decoration, enabled: Bool) {
        guard decoration.implemented else { return }
        var selection = decorationSelection
        selection.items.removeAll { $0 == decoration.rawValue }
        if enabled { selection.items.append(decoration.rawValue) }
        decorationSelection = selection
    }
    private func persist() { if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: Self.storageKey) } }
}

struct AppearanceControls: View {
    @ObservedObject var store: ThemeStore
    var query: String
    @Binding var nightlight: Bool
    @Environment(\.platenTheme) private var theme
    static func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in:.whitespacesAndNewlines)
        return query.isEmpty
            || "Тема оформление Classic Gothic Romance Ночник Ночной свет цвет яркость ширина луча каретка".localizedCaseInsensitiveContains(query)
            || "Appearance and light theme night light nightlight color brightness light brightness beam width follow the carriage".localizedCaseInsensitiveContains(query)
            || LightColor.allCases.contains { $0.title.localizedCaseInsensitiveContains(query) || Localizer.text($0.title,language:.en).localizedCaseInsensitiveContains(query) }
    }
    private var visible: Bool { Self.matches(query) }
    var body: some View {
        if visible {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    VText("Тема").frame(width: 48, alignment: .leading)
                    ForEach(Theme.allCases) { option in
                        Button { store.theme = option } label: {
                            VText(value:option.title).frame(maxWidth: .infinity).padding(.vertical, 7)
                        }.buttonStyle(.plain)
                            .foregroundStyle(store.theme == option && theme == .gothicRomance ? theme.palette.text : theme.palette.panelText)
                            .background(store.theme == option ? theme.palette.accent.opacity(theme == .classic ? 0.45 : 1) : theme.palette.bronze.opacity(0.10), in: RoundedRectangle(cornerRadius: 4))
                            .accessibilityAddTraits(store.theme == option ? .isSelected : [])
                    }
                }
                Toggle(v:"Ночной свет", isOn: $nightlight).toggleStyle(AppearanceToggleStyle())
                VStack(alignment:.leading,spacing:6) {
                    VText("Свет")
                    LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:6) {
                    ForEach(LightColor.allCases, id: \.self) { option in
                        Button { store.setCarriageColor(option) } label: {
                            VText(value:option.title).frame(maxWidth: .infinity).padding(.vertical, 6)
                        }.buttonStyle(.plain)
                            .background(store.editorLighting.color == option ? theme.palette.accent.opacity(theme == .classic ? 0.45 : 1) : theme.palette.bronze.opacity(0.10), in: RoundedRectangle(cornerRadius: 4))
                            .accessibilityAddTraits(store.editorLighting.color == option ? .isSelected : [])
                    }
                }
                }
                VStack(spacing: 7) {
                    HStack { VText("Яркость"); Spacer(); VText("\(Int(store.lighting.brightness * 100))%") }
                    AppearanceSlider(value: binding(\.brightness), range: 0...1).vAccessibilityLabel("Яркость света")
                    HStack { VText("Ширина луча"); Spacer(); VText("\(Int(store.lighting.width * 100))%") }
                    AppearanceSlider(value: binding(\.width), range: 0.55...1.5).vAccessibilityLabel("Ширина луча")
                }
                Toggle(v:"Следовать за кареткой", isOn: binding(\.followsCarriage)).toggleStyle(AppearanceToggleStyle())
                VText("Цвет сохраняется отдельно для каждой каретки. Яркость, ширина и следование — отдельно для каждой темы. Выключатель ночника — общий. Светлые оттенки приглушаются для читаемости.").font(.system(size: 10, design: .monospaced)).foregroundStyle(theme.palette.panelText.opacity(0.75))
                Rectangle().fill(theme.palette.bronze.opacity(0.35)).frame(height: 0.5)
            }.font(.system(size: 12, design: .monospaced)).tint(theme == .classic ? Color(red: 0.39, green: 0.48, blue: 0.32) : theme.palette.accent)
        }
    }
    private func binding<T>(_ path: WritableKeyPath<Lighting, T>) -> Binding<T> {
        Binding(get: { store.lighting[keyPath: path] }, set: { value in var light = store.lighting; light[keyPath: path] = value; store.lighting = light })
    }
}

struct AppearanceToggleStyle: ToggleStyle {
    @Environment(\.platenTheme) private var theme
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack {
                configuration.label
                Spacer()
                Capsule().fill(configuration.isOn ? (theme == .classic ? Color(hex: 0x657B51) : theme.palette.accent) : theme.palette.bronze.opacity(0.25))
                    .frame(width: 33, height: 19)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(theme == .classic ? .white : theme.palette.text).frame(width: 15, height: 15).padding(2)
                    }
            }.frame(minHeight:32).contentShape(Rectangle())
        }.buttonStyle(.plain).vAccessibilityValue(value:configuration.isOn ? "Включено" : "Выключено")
    }
}

struct AppearanceSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    @Environment(\.platenTheme) private var theme
    @FocusState private var focused: Bool
    var body: some View {
        GeometryReader { geo in
            let fraction = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
            let span = max(1, geo.size.width - 14)
            ZStack(alignment: .leading) {
                Capsule().fill(theme.palette.bronze.opacity(0.25)).frame(height: 3)
                Capsule().fill(theme == .classic ? Color(hex: 0x657B51) : theme.palette.accent).frame(width: max(3, span * fraction + 7), height: 3)
                Circle().fill(theme.palette.panelText).frame(width: 12, height: 12).offset(x: span * fraction)
            }.frame(height: 22).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                    focused = true
                    value = range.lowerBound + min(1, max(0, (event.location.x - 7) / span)) * (range.upperBound - range.lowerBound)
                })
        }.frame(height: 22).focusable().focused($focused)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(focused ? theme.palette.bronze : .clear, lineWidth: 1))
            .onMoveCommand { direction in
                if direction == .left || direction == .down { adjust(-0.05) }
                if direction == .right || direction == .up { adjust(0.05) }
            }
            .accessibilityElement().vAccessibilityValue("\(Int(value * 100)) процентов")
            .accessibilityAdjustableAction { direction in adjust(direction == .increment ? 0.05 : -0.05) }
    }
    private func adjust(_ delta: Double) { value = min(range.upperBound, max(range.lowerBound, value + delta)) }
}
