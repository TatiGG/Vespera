import SwiftUI
import AppKit

// Shared value used by the native editor, Studio, and document persistence.
enum PaperStyle: String, Codable, CaseIterable, Identifiable {
    case cream, parchment, charcoal, burgundy
    var id: Self { self }
    var title: String { switch self { case .cream: return "Кремовая"; case .parchment: return "Пергамент"; case .charcoal: return "Угольная"; case .burgundy: return "Бордовая" } }
    var base: InkRGB { switch self { case .cream: return .hex(0xE4D5BE); case .parchment: return .hex(0xCBB18A); case .charcoal: return .hex(0x171416); case .burgundy: return .hex(0x43141E) } }
    var fiberDensity: Double { switch self { case .cream: return 135; case .parchment: return 75; case .charcoal: return 110; case .burgundy: return 150 } }
    var dark: Bool { self == .charcoal || self == .burgundy }
}
enum InkColor: String, Codable, CaseIterable, Identifiable {
    case black, wine, red, gold
    var id: Self { self }
    var title: String { switch self { case .black: return "Чёрный"; case .wine: return "Винный"; case .red: return "Красный"; case .gold: return "Золотистый" } }
    var rgb: InkRGB { switch self { case .black: return .hex(0x211B1D); case .wine: return .hex(0x6C2338); case .red: return .hex(0xA92D40); case .gold: return .hex(0xB59A59) } }
}
struct InkRGB: Equatable {
    let red: Double, green: Double, blue: Double
    static func hex(_ value: UInt32) -> Self { Self(red: Double(value >> 16 & 255)/255, green: Double(value >> 8 & 255)/255, blue: Double(value & 255)/255) }
    var color: Color { Color(red: red, green: green, blue: blue) }
    var native: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
    func blend(toward other: Self, amount: Double) -> Self {
        let t = min(1, max(0, amount))
        return Self(red: red + (other.red-red)*t, green: green + (other.green-green)*t, blue: blue + (other.blue-blue)*t)
    }
    var luminance: Double {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126*linear(red) + 0.7152*linear(green) + 0.0722*linear(blue)
    }
    func contrast(with other: Self) -> Double { (max(luminance,other.luminance)+0.05)/(min(luminance,other.luminance)+0.05) }
}
struct LetterAppearance: Codable, Equatable {
    var paperStyle: PaperStyle = .charcoal
    var inkColor: InkColor = .wine
    var inkIntensity: Double = 1
    var agingIntensity: Double = 0.25
    var frameStyle: FrameStyle = .none
    init(paperStyle: PaperStyle = .charcoal, inkColor: InkColor = .wine, inkIntensity: Double = 1, agingIntensity: Double = 0.25, frameStyle: FrameStyle = .none) {
        self.paperStyle = paperStyle; self.inkColor = inkColor
        self.inkIntensity = inkIntensity; self.agingIntensity = agingIntensity; self.frameStyle = frameStyle
    }
    private enum CodingKeys: String, CodingKey { case paperStyle, inkColor, inkIntensity, agingIntensity, frameStyle }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        paperStyle = (try? values.decode(PaperStyle.self, forKey: .paperStyle)) ?? .charcoal
        inkColor = (try? values.decode(InkColor.self, forKey: .inkColor)) ?? .wine
        inkIntensity = (try? values.decode(Double.self, forKey: .inkIntensity)) ?? 1
        agingIntensity = (try? values.decode(Double.self, forKey: .agingIntensity)) ?? 0.25
        frameStyle = (try? values.decode(FrameStyle.self, forKey: .frameStyle)) ?? .none
        self = validated()
    }
    func validated() -> Self {
        var result = self
        result.inkIntensity = inkIntensity.isFinite ? min(1, max(0.4, inkIntensity)) : 1
        result.agingIntensity = agingIntensity.isFinite ? min(1, max(0, agingIntensity)) : 0.25
        return result
    }
    // Never use transparency to simulate wear: even the faintest glyph retains contrast.
    func ink(atUTF16 index: Int = 0) -> InkRGB {
        let settings = validated()
        let variation = Double((UInt64(max(0,index)) &* 37 &+ 11) % 17) / 300
        let base = paperStyle.base
        var candidate = inkColor.rgb.blend(toward: base, amount: (1-settings.inkIntensity)*0.24 + variation)
        let target = paperStyle.dark ? InkRGB.hex(0xF7E8D4) : InkRGB.hex(0x140D10)
        // Deliberately exceed 4.5:1 to leave room for the existing lighting and texture.
        for _ in 0..<60 {
            if candidate.contrast(with: base) >= 5.5 { break }
            candidate = candidate.blend(toward: target, amount: 0.07)
        }
        return candidate
    }
}

struct LetterPaperSurface: View {
    let appearance: LetterAppearance
    var body: some View {
        let settings = appearance.validated()
        ZStack {
            settings.paperStyle.base.color
            Canvas { context, size in
                var seed: UInt64 = 58491
                func random() -> Double { seed = seed &* 6364136223846793005 &+ 1; return Double(seed >> 33)/Double(UInt32.max >> 1) }
                for _ in 0..<Int(size.width*size.height/settings.paperStyle.fiberDensity) {
                    let x = random()*size.width, y = random()*size.height
                    var fiber = Path()
                    fiber.move(to: CGPoint(x:x,y:y))
                    fiber.addLine(to: CGPoint(x:x+0.4+random()*2.2,y:y+random()-0.5))
                    context.stroke(fiber, with: .color((random() > 0.5 ? Color.white : Color.black).opacity(0.07 + settings.agingIntensity*0.08)), lineWidth: 0.5)
                }
            }
            RadialGradient(colors: [.clear, Color(hex: 0x382319).opacity(settings.agingIntensity * (settings.paperStyle.dark ? 0.20 : 0.22))], center: .center, startRadius: 40, endRadius: 700)
        }.allowsHitTesting(false)
    }
}

struct LetterAppearanceControls: View {
    @Binding var appearance: LetterAppearance?
    @Environment(\.platenTheme) private var theme
    private var current: LetterAppearance { appearance ?? LetterAppearance(paperStyle: theme == .classic ? .cream : .charcoal) }
    static func matches(_ query: String) -> Bool { query.isEmpty || "Бумага и чернила кремовая состаренный пергамент угольная бордовая чёрный винный красный золотистый интенсивность старение рамка шипы розы викторианский орнамент".localizedCaseInsensitiveContains(query) }
    private func binding<T>(_ key: WritableKeyPath<LetterAppearance,T>) -> Binding<T> {
        Binding(get: { current[keyPath:key] }, set: { value in var next = current; next[keyPath:key] = value; appearance = next.validated() })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110))], spacing: 10) {
                ForEach(PaperStyle.allCases) { paper in
                    Button { var next = current; next.paperStyle = paper; appearance = next } label: {
                        VStack(spacing: 6) {
                            LetterPaperSurface(appearance: LetterAppearance(paperStyle: paper)).frame(height: 44)
                                .overlay(VText("Aa Яя").foregroundStyle(LetterAppearance(paperStyle: paper, inkColor: current.inkColor).ink().color))
                                .clipShape(RoundedRectangle(cornerRadius: 3))
                                .overlay(RoundedRectangle(cornerRadius: 3).stroke(current.paperStyle == paper && appearance != nil ? theme.palette.bronze : .clear, lineWidth: 2))
                            VText(value:paper.title).font(.system(size: 10, design: .monospaced))
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).vAccessibilityLabel("Бумага: \(paper.title)")
                        .accessibilityAddTraits(current.paperStyle == paper && appearance != nil ? .isSelected : [])
                }
            }
            StudioPicker("Чернила",selection:binding(\.inkColor),options:InkColor.allCases,title:{$0.title})
            VStack(spacing: 7) {
                HStack { VText("Интенсивность чернил"); Spacer(); VText("\(Int(current.validated().inkIntensity*100))%") }
                AppearanceSlider(value: binding(\.inkIntensity), range: 0.4...1).vAccessibilityLabel("Интенсивность чернил")
                HStack { VText("Старение бумаги"); Spacer(); VText("\(Int(current.validated().agingIntensity*100))%") }
                AppearanceSlider(value: binding(\.agingIntensity), range: 0...1).vAccessibilityLabel("Старение бумаги")
            }
            StudioPicker("Рамка",selection:binding(\.frameStyle),options:FrameStyle.allCases,title:{$0.title})
            ZStack {
                LetterPaperSurface(appearance: current)
                LetterFrameView(style: current.frameStyle, dark: current.paperStyle.dark, preview: true)
            }.frame(height: 90)
                .overlay(VText("Дорогой друг…\nA letter to remember.").font(.system(size: 14, design: .monospaced)).foregroundStyle(current.ink().color).padding(10))
                .clipShape(RoundedRectangle(cornerRadius: 3)).vAccessibilityLabel("Предпросмотр бумаги и чернил")
            VText("На тёмной бумаге чернила осветляются для читаемости. Износ деликатный. Оформление сохраняется автоматически в текущем письме.")
                .font(.system(size: 10, design: .monospaced)).foregroundStyle(theme.palette.panelText.opacity(0.7))
            Button(v:"Вернуть оформление темы") { appearance = nil }.buttonStyle(.plain).foregroundStyle(theme.palette.bronze)
        }.font(.system(size: 12, design: .monospaced))
    }
}

/// Temporary display attributes never enter text storage, undo history or the plain-text document.
final class LetterInkLayoutManager: NSLayoutManager {
    var impression: InkImpression? {
        didSet {
            for impression in [oldValue,impression].compactMap({$0}) {
                let length = textStorage?.length ?? 0
                if impression.range.location < length {
                    invalidateDisplay(forCharacterRange:NSIntersectionRange(impression.range,NSRange(location:0,length:length)))
                }
            }
        }
    }
    var letterAppearance: LetterAppearance? {
        didSet { if oldValue != letterAppearance { invalidateDisplay(forCharacterRange: NSRange(location: 0, length: textStorage?.length ?? 0)) } }
    }
    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        if let appearance = letterAppearance, let storage = textStorage {
            let text = storage.string as NSString
            let marked = firstTextView?.markedRange() ?? NSRange(location: NSNotFound, length: 0)
            var index = characters.location
            while index < NSMaxRange(characters) && index < text.length {
                let range = text.rangeOfComposedCharacterSequence(at: index)
                if marked.location == NSNotFound || NSIntersectionRange(range, marked).length == 0 {
                    let color = appearance.ink(atUTF16: range.location).native
                    if (temporaryAttribute(.foregroundColor, atCharacterIndex: index, effectiveRange: nil) as? NSColor) != color {
                        addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: range)
                    }
                }
                index = NSMaxRange(range)
            }
        } else {
            removeTemporaryAttribute(.foregroundColor, forCharacterRange: characters)
        }
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let impression, impression.strength > 0, let storage = textStorage,
              NSMaxRange(impression.range) <= storage.length, NSIntersectionRange(characters,impression.range).length > 0,
              firstTextView?.hasMarkedText() != true else { return }
        let range = glyphRange(forCharacterRange:impression.range,actualCharacterRange:nil)
        let visible = NSIntersectionRange(range,glyphsToShow)
        guard visible.length > 0 else { return }
        guard (firstTextView?.selectedRange().length ?? 0) == 0, let context = NSGraphicsContext.current?.cgContext else { return }
        // A second low-opacity ink pass, never an attributed-text edit or delayed glyph.
        context.saveGState()
        context.setBlendMode(letterAppearance?.paperStyle.dark == false ? .plusDarker : .plusLighter)
        context.setAlpha(impression.strength*0.14)
        super.drawGlyphs(forGlyphRange:visible,at:origin)
        context.restoreGState()
    }
}
