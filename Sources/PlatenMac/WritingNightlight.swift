import SwiftUI
import AppKit

struct LightRGB: Equatable {
    let red: Double, green: Double, blue: Double
    init(_ red: Double, _ green: Double, _ blue: Double) { self.red = red; self.green = green; self.blue = blue }
    init(_ color: Color) {
        let rgb = NSColor(color).usingColorSpace(.sRGB)!
        self.init(Double(rgb.redComponent), Double(rgb.greenComponent), Double(rgb.blueComponent))
    }
    func blended(over base: LightRGB, alpha: Double) -> LightRGB {
        LightRGB(red * alpha + base.red * (1 - alpha), green * alpha + base.green * (1 - alpha), blue * alpha + base.blue * (1 - alpha))
    }
    var luminance: Double {
        func linear(_ component: Double) -> Double { component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
    func contrast(with other: LightRGB) -> Double {
        (max(luminance, other.luminance) + 0.05) / (min(luminance, other.luminance) + 0.05)
    }
}
extension LightColor {
    /// Editor only: the splash retains its approved original RGB field.
    var writingRGB: LightRGB {
        switch self {
        case .red: return LightRGB(0.72, 0.055, 0.12)
        default: let value = rgb; return LightRGB(value.0, value.1, value.2)
        }
    }
}

enum LightReadability {
    static func surface(for theme: Theme) -> LightRGB {
        // Conservatively include the brightest white wash of the stationary paper surface.
        LightRGB(1, 1, 1).blended(over: LightRGB(theme.palette.surface), alpha: 0.035)
    }
    static func maximumOpacity(theme: Theme, color: LightColor) -> Double {
        let base = surface(for: theme), text = LightRGB(theme.palette.text), light = color.writingRGB
        if text.contrast(with: light) >= 4.5 { return 1 }
        var lower = 0.0, upper = 1.0
        for _ in 0..<24 {
            let mid = (lower + upper) / 2
            if text.contrast(with: light.blended(over: base, alpha: mid)) >= 4.5 { lower = mid } else { upper = mid }
        }
        return lower
    }
}

struct WritingNightlightView: View {
    let theme: Theme
    let lighting: Lighting
    let enabled: Bool
    let layout: EditorLayout
    let carriageX: CGFloat
    var mechanicalLift: Double = 0
    static func sourceX(lighting: Lighting, carriageX: CGFloat, parkedX: CGFloat) -> CGFloat {
        lighting.followsCarriage ? carriageX : parkedX
    }
    var body: some View {
        let light = lighting.validated()
        if enabled && light.brightness > 0 {
            LightBeam(color: light.color, brightness: light.brightness * LightReadability.maximumOpacity(theme: theme, color: light.color), writing: true)
                .frame(width: layout.size.width * 1.15 * light.width, height: layout.lampY - (light.followsCarriage ? mechanicalLift : 0))
                .position(x: Self.sourceX(lighting: light, carriageX: carriageX, parkedX: layout.carriageX), y: (layout.lampY - (light.followsCarriage ? mechanicalLift : 0)) / 2)
                .allowsHitTesting(false)
        }
    }
}

/// Observe only the light layer during an impulse; the editor and stationary paper do not redraw for it.
struct ResponsiveWritingNightlight: View {
    let theme: Theme
    let lighting: Lighting
    let enabled: Bool
    let layout: EditorLayout
    let carriageX: CGFloat
    @ObservedObject var feedback: TypingFeedbackController
    let responseEnabled: Bool
    var body: some View {
        WritingNightlightView(theme:theme,lighting:lighting,enabled:enabled,layout:layout,carriageX:carriageX,
                             mechanicalLift:responseEnabled ? feedback.lift : 0)
    }
}
