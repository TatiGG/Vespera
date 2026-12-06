import SwiftUI

struct FocusPresentation {
    static func lighting(_ lighting: Lighting, enabled: Bool) -> Lighting {
        guard enabled else { return lighting }
        var result = lighting.validated()
        result.brightness *= 0.55
        return result
    }
    static func atmosphere(_ settings: AtmosphereSettings) -> AtmosphereSettings {
        var result = settings
        if settings.focusMode { result.rosesAnimated = false }
        return result
    }
    enum EscapeAction: Equatable { case none, studio, library, focus }
    static func escape(studio: Bool, library: Bool, focused: Bool, modal: Bool) -> EscapeAction {
        if modal { return .none }
        if library { return .library }
        if studio { return .studio }
        return focused ? .focus : .none
    }
}
struct FocusEdgeShade: View {
    var body: some View {
        GeometryReader { geometry in
            HStack(spacing:0) {
                LinearGradient(colors:[.black.opacity(0.42),.clear],startPoint:.leading,endPoint:.trailing).frame(width:45)
                Spacer(minLength:0)
                LinearGradient(colors:[.clear,.black.opacity(0.42)],startPoint:.leading,endPoint:.trailing).frame(width:45)
            }.frame(width:geometry.size.width,height:geometry.size.height)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
