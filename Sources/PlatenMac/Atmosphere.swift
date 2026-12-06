import SwiftUI
import AppKit

enum DecorationMovement: String, Codable, CaseIterable, Identifiable {
    case off, minimal, normal
    var id: Self { self }
    var title: String { switch self { case .off: return "Выключено"; case .minimal: return "Минимально"; case .normal: return "Обычно" } }
    var amplitude: Double { switch self { case .off: return 0; case .minimal: return 0.45; case .normal: return 0.95 } }
}
struct AtmosphereSettings: Codable, Equatable {
    var rosesAnimated = true
    var movement: DecorationMovement = .minimal
    var inkImpression = true
    var mechanismResponse = true
    var carriageGlow = true
    var focusMode = false
    var ambientEnabled = false
    var ambientVolume: Double = 0.22
    static let storageKey = "PlatenMac.atmosphere.v1"
    init(rosesAnimated: Bool = true, movement: DecorationMovement = .minimal, inkImpression: Bool = true, mechanismResponse: Bool = true, carriageGlow: Bool = true, focusMode: Bool = false, ambientEnabled: Bool = false, ambientVolume: Double = 0.22) {
        self.rosesAnimated = rosesAnimated; self.movement = movement
        self.inkImpression = inkImpression; self.mechanismResponse = mechanismResponse; self.carriageGlow = carriageGlow
        self.focusMode = focusMode; self.ambientEnabled = ambientEnabled
        self.ambientVolume = ambientVolume.isFinite ? min(1,max(0,ambientVolume)) : 0.22
    }
    private enum CodingKeys: String, CodingKey { case rosesAnimated, movement, inkImpression, mechanismResponse, carriageGlow, focusMode, ambientEnabled, ambientVolume }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy:CodingKeys.self)
        rosesAnimated = (try? values.decode(Bool.self,forKey:.rosesAnimated)) ?? true
        movement = (try? values.decode(DecorationMovement.self,forKey:.movement)) ?? .minimal
        inkImpression = (try? values.decode(Bool.self,forKey:.inkImpression)) ?? true
        mechanismResponse = (try? values.decode(Bool.self,forKey:.mechanismResponse)) ?? true
        carriageGlow = (try? values.decode(Bool.self,forKey:.carriageGlow)) ?? true
        focusMode = (try? values.decode(Bool.self,forKey:.focusMode)) ?? false
        ambientEnabled = (try? values.decode(Bool.self,forKey:.ambientEnabled)) ?? false
        let volume = (try? values.decode(Double.self,forKey:.ambientVolume)) ?? 0.22
        ambientVolume = volume.isFinite ? min(1,max(0,volume)) : 0.22
    }
    func runs(reduceMotion: Bool, windowActive: Bool, decorations: [Decoration]) -> Bool {
        rosesAnimated && movement != .off && !reduceMotion && windowActive && decorations.contains(.roses)
    }
}
struct DecorationMotionFrame: Equatable {
    var branchDegrees: Double = 0
    var roseOffset = CGSize.zero
    var petal: Petal?
    struct Petal: Equatable {
        let progress: Double
        let drift: Double
        let fall: Double
        let rotation: Double
        let opacity: Double
    }
    /// At most one petal per branch, no arrays of particles or queued animation work.
    static func sample(time: TimeInterval, right: Bool, movement: DecorationMovement) -> Self {
        guard movement != .off, time.isFinite else { return Self() }
        let time = max(0,time)
        let phase = time * (movement == .minimal ? 0.18 : 0.22) + (right ? 1.7 : 0)
        var frame = Self(branchDegrees: sin(phase)*movement.amplitude,
                         roseOffset:CGSize(width:sin(phase*0.8)*movement.amplitude*0.45,height:sin(phase*0.6)*movement.amplitude*0.3))
        let period: Double = movement == .minimal ? 140 : 86
        let duration: Double = movement == .minimal ? 5 : 7
        let start = period/2 + (right ? period/2 : 0)
        if time >= start {
            let cycle = (time-start).truncatingRemainder(dividingBy:period)
            if cycle < duration {
                let p = cycle/duration
                frame.petal = Petal(progress:p,drift:sin(p * .pi * 2)*5,fall:p*(movement == .minimal ? 65 : 92),rotation:sin(p * .pi)*28,opacity:min(1,p*8)*min(1,(1-p)*5)*0.65)
            }
        }
        return frame
    }
    static func petalCenter(frame: CGRect, right: Bool, petal: Petal, railY: CGFloat) -> CGPoint {
        CGPoint(x:frame.midX + petal.drift,y:min(railY-75,(right ? frame.maxY-26 : frame.minY+26)+petal.fall))
    }
}
struct AtmosphereControls: View {
    @ObservedObject var store: ThemeStore
    var sound: TypewriterSoundController? = nil
    @Environment(\.platenTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static func matches(_ query: String) -> Bool {
        query.isEmpty || "Атмосфера анимация розы шипы движение интенсивность лепестки эффекты печати чернила отклик механизм свечение каретки Focus Mode фокус фоновый звук громкость атмосферы Reduce Motion".localizedCaseInsensitiveContains(query)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Toggle(v:"Анимация роз и шипов",isOn:Binding(get:{store.atmosphere.rosesAnimated},set:{store.atmosphere.rosesAnimated = $0})).toggleStyle(AppearanceToggleStyle())
            StudioPicker("Интенсивность движения",selection:Binding(get:{store.atmosphere.movement},set:{store.atmosphere.movement = $0}),options:DecorationMovement.allCases,title:{$0.title})
            Rectangle().fill(theme.palette.bronze.opacity(0.27)).frame(height:0.5)
            Toggle(v:"Проявление чернил",isOn:Binding(get:{store.atmosphere.inkImpression},set:{store.atmosphere.inkImpression = $0})).toggleStyle(AppearanceToggleStyle())
            Toggle(v:"Отклик механизма",isOn:Binding(get:{store.atmosphere.mechanismResponse},set:{store.atmosphere.mechanismResponse = $0})).toggleStyle(AppearanceToggleStyle())
            Toggle(v:"Свечение каретки",isOn:Binding(get:{store.atmosphere.carriageGlow},set:{store.atmosphere.carriageGlow = $0})).toggleStyle(AppearanceToggleStyle())
            VText("Текст появляется сразу. Эффекты краткие, без очереди при быстром вводе; вставка и история не запускают их. Уменьшение движения macOS отключает новые эффекты.").font(.system(size:10,design:.monospaced)).foregroundStyle(theme.palette.panelText.opacity(0.7))
            Rectangle().fill(theme.palette.bronze.opacity(0.27)).frame(height:0.5)
            Toggle(v:"Focus Mode",isOn:Binding(get:{store.atmosphere.focusMode},set:{store.atmosphere.focusMode = $0})).toggleStyle(AppearanceToggleStyle())
            VText("Cmd+Shift+F — переключить. Escape — выйти после закрытия панелей.").font(.system(size:10,design:.monospaced)).foregroundStyle(theme.palette.panelText.opacity(0.7))
            Toggle(v:"Фоновый звук",isOn:Binding(get:{store.atmosphere.ambientEnabled},set:{store.atmosphere.ambientEnabled = $0})).toggleStyle(AppearanceToggleStyle())
            HStack { VText("Громкость атмосферы"); Spacer(); VText("\(Int(min(1,max(0,store.atmosphere.ambientVolume))*100))%") }
            AppearanceSlider(value:Binding(get:{store.atmosphere.ambientVolume},set:{store.atmosphere.ambientVolume = $0}),range:0...1).vAccessibilityLabel("Громкость атмосферы")
            VText("Тихий синтезированный гул без внешних сервисов. Пауза при скрытом окне или неактивном приложении; общий выключатель звуков действует и здесь.").font(.system(size:10,design:.monospaced)).foregroundStyle(theme.palette.panelText.opacity(0.7))
            if let sound { AtmosphericAudioStatus(sound:sound) }
            VText(value:reduceMotion ? "Включено уменьшение движения macOS: декор остаётся неподвижным." : "Медленное покачивание и редкие лепестки. Движения приостанавливаются, когда окно скрыто или приложение неактивно.")
                .font(.system(size:10,design:.monospaced)).foregroundStyle(theme.palette.panelText.opacity(0.7))
            VText("Настройки общие для тем. Украшения можно скрыть в разделе «Украшения».")
                .font(.system(size:10,design:.monospaced)).foregroundStyle(theme.palette.panelText.opacity(0.7))
        }.font(.system(size:12,design:.monospaced))
    }
}

/// Observes visibility without polling. No timer exists while motion is suspended.
struct DecorationWindowActivity: NSViewRepresentable {
    @Binding var active: Bool
    func makeNSView(context: Context) -> ActivityView { let view = ActivityView(); view.changed = { active = $0 }; return view }
    func updateNSView(_ view: ActivityView,context: Context) { view.changed = { active = $0 }; view.report() }
    static func dismantleNSView(_ view: ActivityView,coordinator: ()) { view.stop() }
    final class ActivityView: NSView {
        var changed: ((Bool)->Void)?
        private var observers: [NSObjectProtocol] = []
        private var last: Bool?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            let names: [Notification.Name] = [NSWindow.didChangeOcclusionStateNotification,NSWindow.didMiniaturizeNotification,NSWindow.didDeminiaturizeNotification,NSApplication.didBecomeActiveNotification,NSApplication.didResignActiveNotification,NSApplication.didHideNotification,NSApplication.didUnhideNotification]
            for name in names { observers.append(NotificationCenter.default.addObserver(forName:name,object:nil,queue:.main) { [weak self] _ in self?.report() }) }
            report()
        }
        func report() {
            let value = NSApp.isActive && window?.occlusionState.contains(.visible) == true && window?.isMiniaturized == false && !NSApp.isHidden
            guard value != last else { return }
            last = value
            DispatchQueue.main.async { [weak self] in guard let self, self.last == value else { return }; self.changed?(value) }
        }
        func stop() { observers.forEach(NotificationCenter.default.removeObserver); observers.removeAll() }
        deinit { stop() }
    }
}

// Proofs can request additional reduction, but cannot override the system setting to enable motion.
private struct DecorationReductionKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var decorationReduceMotionForProof: Bool {
        get { self[DecorationReductionKey.self] }
        set { self[DecorationReductionKey.self] = newValue }
    }
}
