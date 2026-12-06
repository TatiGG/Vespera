import SwiftUI
import AppKit

/// Semantic input events only: no character-count estimates and no effects for paste/history/navigation.
struct TypingEffectPolicy {
    private var document: UUID?
    private var previousTime: TimeInterval?
    mutating func accepts(_ update: CaretUpdate, reduceMotion: Bool) -> Bool {
        if document != update.documentID || update.cause == .document {
            document = update.documentID; previousTime = nil
            return false
        }
        guard !reduceMotion else { previousTime = nil; return false }
        guard update.cause == .typing || update.cause == .lineBreak || update.cause == .deletion else { return false }
        let previous = previousTime
        previousTime = update.timestamp
        return previous == nil || update.timestamp - previous! >= 0.060
    }
    static func clears(_ cause: CaretUpdateCause) -> Bool {
        cause == .document || cause == .bulkEdit || cause == .burst || cause == .navigation
    }
}
struct InkImpression: Equatable {
    let range: NSRange
    let strength: Double
    static func range(in text: String, selection: NSRange, marked: Bool) -> NSRange? {
        let text = text as NSString
        guard !marked, selection.length == 0, selection.location > 0, selection.location <= text.length else { return nil }
        let range = text.rangeOfComposedCharacterSequence(at:selection.location-1)
        guard NSMaxRange(range) == selection.location else { return nil }
        return range
    }
    static func strength(age: TimeInterval) -> Double { pow(max(0,min(1,1-age/0.18)),2) }
}

@MainActor final class TypingFeedbackController: ObservableObject {
    @Published private(set) var strength: Double = 0
    @Published private(set) var lift: Double = 0
    private var policy = TypingEffectPolicy()
    private var task: Task<Void,Never>?
    private(set) var pulses = 0
    func handle(_ update: CaretUpdate, settings: AtmosphereSettings, reduceMotion: Bool, enabled: Bool) {
        let accepted = policy.accepts(update,reduceMotion:reduceMotion)
        guard enabled, !reduceMotion, settings.mechanismResponse || settings.carriageGlow else { stop(); return }
        if TypingEffectPolicy.clears(update.cause) { stop(); return }
        let strike = update.cause == .typing && settings.mechanismResponse
        guard accepted || strike else { return }
        let startingLift = lift
        if !strike { lift = 0 }
        task?.cancel()
        pulses += 1
        if accepted { strength = 1 }
        task = Task { @MainActor [weak self] in
            let start = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                do { try await Task.sleep(for:.milliseconds(8)) } catch { return }
                guard let self else { return }
                let age = ProcessInfo.processInfo.systemUptime-start
                self.strength = accepted ? InkImpression.strength(age:age) : 0
                self.lift = strike ? MechanicalStrike.lift(age:age,startingAt:startingLift) : 0
                if age >= 0.18 { break }
            }
        }
    }
    func stop() { task?.cancel(); task = nil; if strength != 0 { strength = 0 }; if lift != 0 { lift = 0 } }
    deinit { task?.cancel() }
}
struct ResponsiveMechanism: View {
    @Environment(\.platenTheme) private var theme
    @ObservedObject var feedback: TypingFeedbackController
    let settings: AtmosphereSettings
    let carriageX: CGFloat
    let reduceMotion: Bool
    var model: CarriageModel = .cat
    var lightColor: LightColor = .amber
    var lightEnabled = true
    var interactive = true
    var toggleLight: () -> Void = {}
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Rectangle().fill(LinearGradient(colors:[.black,theme.palette.railReflection,.black],startPoint:.top,endPoint:.bottom)).frame(height:27).shadow(color:.black.opacity(0.5),radius:8,y:7)
                HStack { collar; Spacer(); collar }.padding(.horizontal,18)
            }.frame(width:geometry.size.width,height:150).allowsHitTesting(false)
            ZStack {
                VStack(spacing:0) {
                    Rectangle().fill(Color(hex:0x252126)).frame(width:24,height:4)
                    Rectangle().fill(Color(hex:0x171416)).frame(width:5,height:18)
                    Rectangle().fill(Color(hex:0xB59A79)).frame(width:24,height:2)
                }.position(x:carriageX,y:geometry.size.height/2-42).allowsHitTesting(false)
                ZStack {
                    CarriageBody(model:model,enabled:lightEnabled,color:lightColor,
                                 glow:settings.carriageGlow && !reduceMotion ? feedback.strength : 0,reduceMotion:reduceMotion)
                    CarriageToggleTarget(model:model,enabled:lightEnabled,interactive:interactive,toggle:toggleLight).disabled(!interactive)
                }.frame(width:146,height:86).position(x:carriageX,y:geometry.size.height/2-14)
            }.offset(y:settings.mechanismResponse && !reduceMotion ? -feedback.lift : 0)

        }.frame(height:150)
    }
    private var collar: some View { RoundedRectangle(cornerRadius:2).fill(Color(white:0.055)).frame(width:19,height:39) }
}
