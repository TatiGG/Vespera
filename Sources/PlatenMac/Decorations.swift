import SwiftUI

struct RoseAndThorns: View {
    let roses: Bool
    let thorns: Bool
    var roseOffset: CGSize = .zero
    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: 26)
            var stem = Path()
            stem.move(to: CGPoint(x: center.x, y: 40))
            stem.addCurve(to: CGPoint(x: center.x - 5, y: size.height), control1: CGPoint(x: center.x - 15, y: 90), control2: CGPoint(x: center.x + 15, y: 130))
            context.stroke(stem, with: .color(Color(hex: 0xB59A79).opacity(0.40)), lineWidth: 1)
            if thorns {
                for i in 0..<5 {
                    let y = 66 + CGFloat(i) * 20
                    let direction: CGFloat = i.isMultiple(of: 2) ? 1 : -1
                    var thorn = Path()
                    thorn.move(to: CGPoint(x: center.x, y: y + 9))
                    thorn.addLine(to: CGPoint(x: center.x + direction * 12, y: y - 4))
                    thorn.addLine(to: CGPoint(x: center.x + direction * 3, y: y + 2))
                    context.fill(thorn, with: .color(Color(hex: 0xB59A79).opacity(0.35)))
                }
            }
            if roses {
                for ring in 0..<3 {
                    let radius = CGFloat(15 - ring * 4)
                    for petal in 0..<5 {
                        let angle = Double(petal) * .pi * 2 / 5 + Double(ring) * 0.7
                        var layer = context
                        layer.translateBy(x: center.x + cos(angle) * radius * 0.35 + roseOffset.width, y: center.y + sin(angle) * radius * 0.35 + roseOffset.height)
                        layer.rotate(by: .radians(angle))
                        let shape = Path(ellipseIn: CGRect(x: -radius, y: -radius * 0.55, width: radius * 1.65, height: radius * 1.1))
                        layer.fill(shape, with: .color(Color(hex: ring == 0 ? 0x43141E : 0x921F32).opacity(0.9)))
                        layer.stroke(shape, with: .color(Color(hex: 0xB59A79).opacity(0.16)), lineWidth: 0.6)
                    }
                }
            }
        }
    }
}


extension Decoration {
    static var available: [Decoration] { allCases.filter(\.implemented) }
    var title: String {
        switch self {
        case .roses: return "Розы и шипы"
        case .thorns: return "Шипы"
        case .heart: return "Сердце"
        case .moon: return "Луна"
        case .key: return "Ключ"
        case .raven: return "Ворон"
        }
    }
}
struct DecorationSelection: Codable, Equatable {
    var enabled = true
    var items: [String]
    func normalized() -> Self {
        var result = self
        var seen = Set<String>()
        // Unknown future identifiers survive unrelated edits, but are never rendered.
        result.items = items.compactMap { item -> String? in
            if item == "moon" || item == "key" { return nil }
            return item == "thorns" ? "roses" : item
        }.filter { seen.insert($0).inserted }
        return result
    }
}
struct DecorationPreferences: Codable, Equatable {
    var classic = DecorationSelection(items: Theme.classic.decorations.map(\.rawValue))
    var gothic = DecorationSelection(items: Theme.gothicRomance.decorations.map(\.rawValue))
}

struct DecorationPlacement: Identifiable {
    enum Kind: String { case branchLeft, branchRight, heart }
    let kind: Kind
    let frame: CGRect
    var id: String { kind.rawValue }
}
enum DecorationEdgeLayout {
    static func placements(size: CGSize, enabled: [Decoration]) -> [DecorationPlacement] {
        var result: [DecorationPlacement] = []
        func add(_ kind: DecorationPlacement.Kind, center: CGPoint, width: CGFloat, height: CGFloat) {
            result.append(DecorationPlacement(kind: kind, frame: CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)))
        }
        let rail = EditorLayout(size: size).railY
        if enabled.contains(.roses) || enabled.contains(.thorns) {
            add(.branchLeft, center: CGPoint(x: 24, y: size.height * 0.38), width: 42, height: 174)
            add(.branchRight, center: CGPoint(x: size.width - 24, y: size.height * 0.43), width: 42, height: 174)
        }
        if enabled.contains(.heart) { add(.heart, center: CGPoint(x: 24, y: min(size.height * 0.66, rail - 95)), width: 28, height: 30) }
        return result
    }
}

/// Original normalized vector paths. No bitmap assets, animation, or external resources.
enum DecorationArtwork {
    static func path(for kind: DecorationPlacement.Kind) -> Path {
        var path = Path()
        switch kind {
        case .heart:
            path.move(to: CGPoint(x: 0.5, y: 0.88))
            path.addCurve(to: CGPoint(x: 0.12, y: 0.30), control1: CGPoint(x: 0.40, y: 0.74), control2: CGPoint(x: -0.02, y: 0.47))
            path.addCurve(to: CGPoint(x: 0.5, y: 0.23), control1: CGPoint(x: 0.20, y: 0.03), control2: CGPoint(x: 0.40, y: 0.05))
            path.addCurve(to: CGPoint(x: 0.88, y: 0.30), control1: CGPoint(x: 0.62, y: 0.05), control2: CGPoint(x: 0.83, y: 0.03))
            path.addCurve(to: CGPoint(x: 0.5, y: 0.88), control1: CGPoint(x: 1.02, y: 0.47), control2: CGPoint(x: 0.62, y: 0.74))
            path.closeSubpath()
        default: break
        }
        return path
    }
}
private struct SmallDecoration: View {
    let kind: DecorationPlacement.Kind
    @Environment(\.platenTheme) private var theme
    var body: some View {
        Canvas { context, size in
            let path = DecorationArtwork.path(for: kind).applying(CGAffineTransform(scaleX: size.width, y: size.height))
            context.fill(path, with: .color(theme.palette.accent.opacity(0.55)))
            context.stroke(path, with: .color(theme.palette.bronze.opacity(0.55)), style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
        }
    }
}
struct EdgeOrnaments: View {
    @Environment(\.platenTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.decorationReduceMotionForProof) private var proofReduction
    @State private var windowActive = false
    @State private var epoch = Date()
    var enabled: [Decoration]? = nil
    var atmosphere = AtmosphereSettings(rosesAnimated: false)
    // Deterministic proofs use a fixed time and never create a display timeline.
    var previewTime: TimeInterval? = nil
    var body: some View {
        let selected = enabled ?? theme.decorations
        let runs = atmosphere.runs(reduceMotion: reduceMotion || proofReduction, windowActive: previewTime != nil || windowActive, decorations: selected)
        Group {
            if let previewTime, runs {
                OrnamentMotionLayer(selected: selected, movement: atmosphere.movement, time: previewTime)
            } else if runs {
                TimelineView(.animation(minimumInterval: atmosphere.movement == .minimal ? 1.0 / 12.0 : 1.0 / 20.0)) { context in
                    OrnamentMotionLayer(selected: selected, movement: atmosphere.movement, time: context.date.timeIntervalSince(epoch))
                }
            } else {
                OrnamentMotionLayer(selected: selected, movement: .off, time: 0)
            }
        }.background(DecorationWindowActivity(active: $windowActive).frame(width: 0, height: 0))
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}
private struct OrnamentMotionLayer: View {
    let selected: [Decoration]
    let movement: DecorationMovement
    let time: TimeInterval
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                ForEach(DecorationEdgeLayout.placements(size: geometry.size, enabled: selected)) { placement in
                    let right = placement.kind == .branchRight
                    let motion = DecorationMotionFrame.sample(time: time, right: right, movement: movement)
                    Group {
                        switch placement.kind {
                        case .branchLeft, .branchRight:
                            RoseAndThorns(roses: true, thorns: true, roseOffset: motion.roseOffset)
                                .rotationEffect(.degrees((right ? 180 : 0) + motion.branchDegrees))
                        default: SmallDecoration(kind: placement.kind)
                        }
                    }.frame(width: placement.frame.width, height: placement.frame.height)
                        .position(x: placement.frame.midX, y: placement.frame.midY)
                    if placement.kind != .heart, let petal = motion.petal {
                        let point = DecorationMotionFrame.petalCenter(frame: placement.frame, right: right, petal: petal, railY: EditorLayout(size: geometry.size).railY)
                        Ellipse().fill(Color(hex: 0x921F32)).overlay(Ellipse().stroke(Color(hex: 0xB59A79).opacity(0.2), lineWidth: 0.4))
                            .frame(width: 5, height: 8).rotationEffect(.degrees(petal.rotation)).opacity(petal.opacity)
                            .position(point)
                    }
                }
            }.mask {
                HStack(spacing: 0) { Rectangle().frame(width: 45); Spacer(minLength: 0); Rectangle().frame(width: 45) }
            }
        }
    }
}

struct DecorationControls: View {
    @ObservedObject var store: ThemeStore
    @Environment(\.platenTheme) private var theme
    static func matches(_ query: String) -> Bool {
        query.isEmpty || "Украшения декор сад подвески розы роза шипы сердце rose heart".localizedCaseInsensitiveContains(query)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(v:"Показывать украшения", isOn: Binding(get: { store.decorationSelection.enabled }, set: { value in var selection = store.decorationSelection; selection.enabled = value; store.decorationSelection = selection })).toggleStyle(AppearanceToggleStyle())
            ForEach(Decoration.available, id: \.self) { decoration in
                Toggle(decoration.title, isOn: Binding(get: { store.decorationSelection.items.contains(decoration.rawValue) }, set: { store.setDecoration(decoration, enabled: $0) })).toggleStyle(AppearanceToggleStyle())
            }
            VText("Выбор сохраняется отдельно для каждой темы. Общий выключатель сохраняет выбранные элементы. Декор остаётся по краям.")
                .font(.system(size: 10, design: .monospaced)).foregroundStyle(theme.palette.panelText.opacity(0.7))
        }.font(.system(size: 12, design: .monospaced)).padding(.vertical, 8)
    }
}
