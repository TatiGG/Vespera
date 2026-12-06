import Foundation

/// Semantic metadata accompanies the existing measured TextKit cursor, never a character-count estimate.
enum CaretUpdateCause: Equatable {
    case typing, deletion, lineBreak, navigation, bulkEdit, burst, document, viewport
    var isEdit: Bool {
        switch self { case .typing, .deletion, .lineBreak, .bulkEdit, .burst: return true; default: return false }
    }
}
struct CaretUpdate {
    let position: CaretPosition
    let documentID: UUID
    let cause: CaretUpdateCause
    let timestamp: TimeInterval
}

/// One report per main-loop batch. Native text changes can precede their insertText/Enter callbacks.
struct CaretReportBatch {
    private var textChanges = 0
    private var explicitEdits = 0
    private var explicitCause: CaretUpdateCause?
    private var bulk = false
    private var document = false
    private var navigation = false
    mutating func noteTextChange() { textChanges += 1 }
    mutating func noteSelection() { navigation = true }
    mutating func noteDocument() { document = true }
    mutating func noteEdit(_ cause: CaretUpdateCause) {
        explicitEdits += 1
        explicitCause = cause
        if cause == .bulkEdit { bulk = true }
    }
    mutating func take() -> CaretUpdateCause {
        defer { self = CaretReportBatch() }
        if document { return .document }
        if bulk { return .bulkEdit }
        if explicitEdits > 1 || textChanges > 1 { return .burst }
        if let explicitCause { return explicitCause }
        if textChanges > 0 { return .bulkEdit }
        return navigation ? .navigation : .viewport
    }
}

/// Only presentation is animated. Input, selection, sound, and persistence never wait for it.
struct CarriageMotionPolicy {
    private var previous: CaretUpdate?
    private var lastEditTimestamp: TimeInterval?
    mutating func duration(for update: CaretUpdate, reduceMotion: Bool) -> TimeInterval {
        let old = previous
        let editInterval = lastEditTimestamp.map { update.timestamp - $0 }
        defer {
            previous = update
            if update.cause == .document { lastEditTimestamp = nil }
            else if update.cause.isEdit { lastEditTimestamp = update.timestamp }
        }
        guard !reduceMotion, old?.documentID == update.documentID else { return 0 }
        switch update.cause {
        case .document, .viewport, .bulkEdit, .burst: return 0
        default: break
        }
        // Repeated typing uses the latest target directly instead of chasing previous animations.
        if update.cause.isEdit, update.cause != .lineBreak, let editInterval, editInterval < 0.060 { return 0 }
        switch update.cause {
        case .typing:
            return abs(update.position.y - (old?.position.y ?? update.position.y)) > 1 ? 0.200 : 0.050
        case .deletion: return 0.040
        case .lineBreak: return 0.220
        case .navigation:
            return abs(update.position.x - (old?.position.x ?? update.position.x)) > 160 ? 0 : 0.035
        default: return 0
        }
    }
}

/// Stable per-editor cache. Policy bookkeeping itself is not observable presentation state.
final class CarriageMotionTracker {
    private var policy = CarriageMotionPolicy()
    func duration(for update: CaretUpdate, reduceMotion: Bool) -> TimeInterval {
        policy.duration(for: update, reduceMotion: reduceMotion)
    }
}

/// One bounded impulse, no spring, no queue. Retriggers start at the current height.
enum MechanicalStrike {
    static let height = 4.0
    static let duration = 0.100
    static func lift(age: TimeInterval, startingAt start: Double = 0) -> Double {
        guard age >= 0, age < duration else { return 0 }
        let start = min(height,max(0,start))
        if age < 0.020 {
            let t = age/0.020
            return start+(height-start)*(1-pow(1-t,2))
        }
        let t = (age-0.020)/0.080
        return height*pow(1-t,2)*(1+2*t)
    }
}
