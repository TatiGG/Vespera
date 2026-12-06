import SwiftUI
import AppKit

/// Shared editing state. The document token isolates stale native callbacks on switching.
final class EditorBuffer: ObservableObject, Identifiable {
    let id = UUID()
    // Synchronous responder-chain guard; never persisted or published as document state.
    var blocksFocusEscape = false
    @Published var documentID = UUID()
    @Published var letterAppearance: LetterAppearance? = nil
    @Published var text: String
    @Published private(set) var focusRequest = 0
    func requestFocus() { focusRequest += 1 }
    @Published var selection = NSRange(location: 0, length: 0)
    private(set) var nativeEpoch = UUID()
    /// Invalidate old native callbacks immediately, before SwiftUI rebuilds after a restore.
    func invalidateNativeEditors() {
        nativeEpoch = UUID()
        activeNativeEditor = nil
        nativeCommitters.removeAll()
    }
    private var activeNativeEditor: UUID?
    private var nativeCommitters: [UUID: @MainActor () -> Void] = [:]
    func registerNativeEditing(_ id: UUID, commit: @escaping @MainActor () -> Void) { nativeCommitters[id] = commit }
    func unregisterNativeEditing(_ id: UUID) {
        nativeCommitters.removeValue(forKey: id)
        if activeNativeEditor == id { activeNativeEditor = nil }
    }
    func activateNativeEditing(_ id: UUID) { activeNativeEditor = id }
    @MainActor func commitNativeEditing() {
        if let activeNativeEditor { nativeCommitters[activeNativeEditor]?() }
    }
    init(text: String = "") { self.text = text }
}

struct CaretPosition: Equatable {
    let x: CGFloat
    let y: CGFloat
    let utf16Index: Int
}

struct CarriageGeometry {
    static func position(caretX: CGFloat, editorOriginX: CGFloat, windowWidth: CGFloat) -> CGFloat {
        // The 146 pt capsule stays between the two rail collars.
        let lower: CGFloat = 96
        let upper = max(lower, windowWidth - 96)
        return min(upper, max(lower, editorOriginX + caretX + 5))
    }
}

/// TextKit owns composition, wrapping, navigation, editing, and its undo history.
final class WritingTextView: NSTextView {
    var compositionEscapeScope: ((Bool) -> Void)?
    var escapeRequested: (() -> Bool)?
    override func cancelOperation(_ sender: Any?) {
        if hasMarkedText() {
            compositionEscapeScope?(true)
            defer { compositionEscapeScope?(false) }
            _ = nextResponder?.tryToPerform(#selector(cancelOperation(_:)), with: sender)
            return
        }
        if escapeRequested?() == true { return }
        _ = nextResponder?.tryToPerform(#selector(cancelOperation(_:)), with: sender)
    }
    private let history = UndoManager()
    override var undoManager: UndoManager? { history }
    @objc func undo(_ sender: Any?) {
        guard isEditable, history.canUndo else { return }
        silentSoundDepth += 1
        defer { silentSoundDepth -= 1 }
        breakUndoCoalescing()
        history.undo()
    }
    @objc func redo(_ sender: Any?) {
        guard isEditable, history.canRedo else { return }
        silentSoundDepth += 1
        defer { silentSoundDepth -= 1 }
        breakUndoCoalescing()
        history.redo()
    }
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(undo(_:)) { return isEditable && history.canUndo }
        if item.action == #selector(redo(_:)) { return isEditable && history.canRedo }
        return super.validateUserInterfaceItem(item)
    }
    var soundEditOccurred: ((TypewriterEditAction) -> Void)?
    var caretEditOccurred: ((CaretUpdateCause) -> Void)?
    private var textMutation = 0
    private var soundEditDepth = 0
    private var silentSoundDepth = 0
    private struct SoundEditSnapshot { let revision: Int; let allowed: Bool; let marked: Bool; let outer: Bool }
    private func beginSoundEdit() -> SoundEditSnapshot {
        let snapshot = SoundEditSnapshot(revision: textMutation, allowed: soundEditDepth == 0 && silentSoundDepth == 0 && isEditable, marked: hasMarkedText(), outer: soundEditDepth == 0)
        soundEditDepth += 1
        return snapshot
    }
    private func endSoundEdit(_ snapshot: SoundEditSnapshot, action: TypewriterEditAction?) {
        soundEditDepth -= 1
        guard snapshot.revision != textMutation || snapshot.marked else { return }
        if snapshot.outer {
            let cause: CaretUpdateCause
            if silentSoundDepth > 0 || action == nil { cause = .bulkEdit }
            else {
                switch action! { case .key, .space: cause = .typing; case .enter: cause = .lineBreak; case .deletion: cause = .deletion }
            }
            caretEditOccurred?(cause)
        }
        guard snapshot.allowed, let action else { return }
        soundEditOccurred?(action)
    }
    override func didChangeText() {
        textMutation += 1
        super.didChangeText()
    }
    override func insertText(_ value: Any, replacementRange: NSRange) {
        let snapshot = beginSoundEdit()
        let text = (value as? NSAttributedString)?.string ?? (value as? String) ?? ""
        super.insertText(value, replacementRange: replacementRange)
        let action: TypewriterEditAction?
        if text == "\n" || text == "\r" || text == "\r\n" { action = .enter }
        else if text == " " { action = .space }
        else { action = !text.isEmpty && (text.count == 1 || snapshot.marked) ? .key : nil }
        endSoundEdit(snapshot, action: action)
    }
    override func insertNewline(_ sender: Any?) {
        let snapshot = beginSoundEdit()
        super.insertNewline(sender)
        endSoundEdit(snapshot, action: .enter)
    }
    override func deleteBackward(_ sender: Any?) {
        let snapshot = beginSoundEdit()
        super.deleteBackward(sender)
        endSoundEdit(snapshot, action: .deletion)
    }
    override func deleteForward(_ sender: Any?) {
        let snapshot = beginSoundEdit()
        super.deleteForward(sender)
        endSoundEdit(snapshot, action: .deletion)
    }
    override func paste(_ sender: Any?) {
        silentSoundDepth += 1; defer { silentSoundDepth -= 1 }
        super.paste(sender)
    }
    override func pasteAsPlainText(_ sender: Any?) {
        silentSoundDepth += 1; defer { silentSoundDepth -= 1 }
        super.pasteAsPlainText(sender)
    }
    override func pasteAsRichText(_ sender: Any?) {
        silentSoundDepth += 1; defer { silentSoundDepth -= 1 }
        super.pasteAsRichText(sender)
    }
    override func cut(_ sender: Any?) {
        silentSoundDepth += 1; defer { silentSoundDepth -= 1 }
        super.cut(sender)
    }
    override func readSelection(from pasteboard: NSPasteboard) -> Bool {
        silentSoundDepth += 1; defer { silentSoundDepth -= 1 }
        return super.readSelection(from: pasteboard)
    }
    override func readSelection(from pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        silentSoundDepth += 1; defer { silentSoundDepth -= 1 }
        return super.readSelection(from: pasteboard, type: type)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        silentSoundDepth += 1; defer { silentSoundDepth -= 1 }
        return super.performDragOperation(sender)
    }
    func soundLinePosition() -> SoundLinePosition? {
        guard window != nil, let manager = layoutManager, let container = textContainer, let caret = caretPosition() else { return nil }
        let index = min((string as NSString).length, max(0, activeInsertionIndex))
        let rect: NSRect
        let start: Int
        if index == (string as NSString).length, manager.extraLineFragmentTextContainer != nil {
            rect = manager.extraLineFragmentRect
            start = index
        } else {
            guard manager.numberOfGlyphs > 0 else { return nil }
            let glyph = manager.glyphIndexForCharacter(at: min(index, max(0, (string as NSString).length - 1)))
            var range = NSRange()
            rect = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &range)
            start = manager.characterRange(forGlyphRange: range, actualGlyphRange: nil).location
        }
        let available = rect.width - container.lineFragmentPadding * 2
        guard available > 0 else { return nil }
        let right = textContainerOrigin.x + rect.maxX - container.lineFragmentPadding
        let characterWidth = Double(max(1, ("0" as NSString).size(withAttributes:[.font:font ?? NSFont.monospacedSystemFont(ofSize:16,weight:.regular)]).width))
        return SoundLinePosition(startUTF16: start, remaining: Double(max(0, right - caret.x)), warningWidth: characterWidth * 8, characterWidth: characterWidth)
    }
    var geometryChanged: (() -> Void)?
    var compositionChanged: (() -> Void)?
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        // AppKit may update marked text without sending textDidChange until composition commits.
        compositionChanged?()
    }
    private var anchor = 0
    private var previousSelection = NSRange(location: 0, length: 0)

    override func setFrameSize(_ newSize: NSSize) {
        let changed = frame.size != newSize
        super.setFrameSize(newSize)
        if changed { geometryChanged?() }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        geometryChanged?()
    }
    override func mouseDown(with event: NSEvent) {
        if !event.modifierFlags.contains(.shift) {
            anchor = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        }
        super.mouseDown(with: event)
        geometryChanged?()
    }
    func selectionChanged() {
        let range = selectedRange()
        if range.length == 0 { anchor = range.location }
        else if previousSelection.length == 0 && anchor != range.location && anchor != NSMaxRange(range) {
            anchor = previousSelection.location
        }
        previousSelection = range
    }
    var activeInsertionIndex: Int {
        let range = selectedRange()
        if range.length == 0 { return range.location }
        return anchor == NSMaxRange(range) ? range.location : NSMaxRange(range)
    }
    func restoreSelection(_ range: NSRange) {
        let count = (string as NSString).length
        let start = min(count, max(0, range.location))
        let length = min(count - start, max(0, range.length))
        anchor = start
        previousSelection = NSRange(location: start, length: length)
        setSelectedRange(previousSelection)
    }

    func caretPosition() -> CaretPosition? {
        guard let manager = layoutManager, let container = textContainer else { return nil }
        let index = min((string as NSString).length, max(0, activeInsertionIndex))
        manager.ensureLayout(forCharacterRange: NSRange(location: index, length: 0))
        if let window {
            // NSTextInputClient returns the actual insertion rect, including soft wraps,
            // ligatures, composed characters, bidi text, and the current text insets.
            let screen = firstRect(forCharacterRange: NSRange(location: index, length: 0), actualRange: nil)
            if screen.origin.x.isFinite && screen.origin.y.isFinite && screen.height > 0 {
                let local = convert(window.convertFromScreen(screen), from: nil)
                return CaretPosition(x: local.minX, y: local.minY, utf16Index: index)
            }
        }
        // TextKit fallback for detached views, empty text, and a trailing newline.
        let origin = textContainerOrigin
        if index == (string as NSString).length && manager.extraLineFragmentTextContainer != nil {
            let rect = manager.extraLineFragmentRect
            return CaretPosition(x: rect.minX + origin.x + container.lineFragmentPadding, y: rect.minY + origin.y, utf16Index: index)
        }
        guard manager.numberOfGlyphs > 0 else {
            return CaretPosition(x: origin.x + container.lineFragmentPadding, y: origin.y, utf16Index: index)
        }
        var glyphRange = NSRange()
        let rect = manager.boundingRect(forGlyphRange: manager.glyphRange(forCharacterRange: NSRange(location: index, length: 0), actualCharacterRange: &glyphRange), in: container)
        return CaretPosition(x: rect.minX + origin.x, y: rect.minY + origin.y, utf16Index: index)
    }
}

@MainActor
final class WritingEditorController: NSObject, NSTextViewDelegate {
    let scrollView: NSScrollView
    let textView: WritingTextView
    private(set) var buffer: EditorBuffer
    var onCaret: ((CaretPosition) -> Void)?
    var onCaretUpdate: ((CaretUpdate) -> Void)?
    private var caretBatch = CaretReportBatch()
    private var typingSettings = AtmosphereSettings()
    private var reducedEffects = false
    private var inkPolicy = TypingEffectPolicy()
    private var inkTask: Task<Void,Never>?
    private(set) var inkPulses = 0
    var onSoundEvent: ((TypewriterEditEvent) -> Void)?
    private var updating = false
    private(set) var reportGeneration = 0
    private var boundsObserver: NSObjectProtocol?
    private var needsFocus = true
    private var enabled = true
    private var lastFocusRequest = -1
    private let commitID = UUID()
    private var loadedDocumentID: UUID?
    private var loadedEpoch: UUID?
    private var isCurrentDocument: Bool { loadedDocumentID == buffer.documentID && loadedEpoch == buffer.nativeEpoch }

    init(buffer: EditorBuffer) {
        self.buffer = buffer
        let container = NSTextContainer(size: NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        let manager = LetterInkLayoutManager()
        manager.addTextContainer(container)
        let storage = NSTextStorage()
        storage.addLayoutManager(manager)
        textView = WritingTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 50), textContainer: container)
        scrollView = NSScrollView(frame: textView.frame)
        super.init()
        textView.minSize = NSSize(width: 0, height: 50)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 0, height: 8)
        textView.font = .monospacedSystemFont(ofSize: 18, weight: .regular)
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.drawsBackground = false
        textView.setAccessibilityLabel("Текст письма")
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = textView
        textView.delegate = self
        textView.compositionEscapeScope = { [weak self] blocked in self?.buffer.blocksFocusEscape = blocked }
        textView.geometryChanged = { [weak self] in
            self?.scheduleCaretReport()
            self?.scheduleFocusIfNeeded()
        }
        textView.caretEditOccurred = { [weak self] cause in
            guard let self, !self.updating, self.isCurrentDocument else { return }
            self.caretBatch.noteEdit(cause)
            self.scheduleCaretReport()
        }
        textView.compositionChanged = { [weak self] in self?.captureNativeChange() }
        textView.soundEditOccurred = { [weak self] action in
            guard let self, !self.updating, self.isCurrentDocument else { return }
            self.onSoundEvent?(TypewriterEditEvent(action: action, documentID: self.buffer.documentID, line: self.textView.soundLinePosition()))
        }
        scrollView.contentView.postsBoundsChangedNotifications = true
        boundsObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.scheduleCaretReport() }
        }
        load(buffer)
    }
    deinit {
        inkTask?.cancel()
        if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
        buffer.unregisterNativeEditing(commitID)
    }

    func load(_ next: EditorBuffer) {
        stopInkImpression()
        caretBatch.noteDocument()
        updating = true
        if next.id != buffer.id {
            // Commit composition into the old in-memory buffer before detaching it.
            if textView.hasMarkedText() { textView.unmarkText() }
            buffer.text = textView.string
            if buffer.selection != textView.selectedRange() { buffer.selection = textView.selectedRange() }
            buffer.unregisterNativeEditing(commitID)
            buffer = next
        }
        if loadedDocumentID != next.documentID || loadedEpoch != next.nativeEpoch {
            if textView.hasMarkedText() { textView.unmarkText() }
            buffer.unregisterNativeEditing(commitID)
        }
        loadedDocumentID = next.documentID
        loadedEpoch = next.nativeEpoch
        textView.undoManager?.removeAllActions()
        textView.string = next.text
        textView.restoreSelection(next.selection)
        textView.sizeToFit()
        textView.scrollRangeToVisible(textView.selectedRange())
        updating = false
        buffer.registerNativeEditing(commitID) { [weak self] in
            guard let self, self.isCurrentDocument else { return }
            if self.textView.hasMarkedText() { self.textView.unmarkText() }
            if self.buffer.text != self.textView.string { self.buffer.text = self.textView.string }
            let selection = self.textView.selectedRange()
            if self.buffer.selection != selection { self.buffer.selection = selection }
        }
        scheduleCaretReport()
    }
    func synchronize(_ next: EditorBuffer) {
        if next.id != buffer.id || next.documentID != loadedDocumentID || next.nativeEpoch != loadedEpoch { load(next) }
        // SwiftUI updates (including theme/slider changes) must never replace marked IME text.
        else if !textView.hasMarkedText() && textView.string != next.text { load(next) }
    }
    func textDidChange(_ notification: Notification) { captureNativeChange() }
    private func captureNativeChange() {
        guard !updating, isCurrentDocument else { return }
        buffer.activateNativeEditing(commitID)
        if buffer.text != textView.string {
            caretBatch.noteTextChange()
            buffer.text = textView.string
        }
        if buffer.selection != textView.selectedRange() { buffer.selection = textView.selectedRange() }
        textView.scrollRangeToVisible(NSRange(location: textView.activeInsertionIndex, length: 0))
        scheduleCaretReport()
    }
    func textViewDidChangeSelection(_ notification: Notification) {
        guard !updating, isCurrentDocument else { return }
        textView.selectionChanged()
        caretBatch.noteSelection()
        if buffer.selection != textView.selectedRange() { buffer.selection = textView.selectedRange() }
        scheduleCaretReport()
    }
    func scheduleCaretReport() {
        reportGeneration += 1
        let generation = reportGeneration
        // Coalesce layout/selection/IME notifications without blocking key events.
        DispatchQueue.main.async { [weak self] in
            guard let self, generation == self.reportGeneration, self.isCurrentDocument, let point = self.textView.caretPosition() else { return }
            let cause = self.caretBatch.take()
            self.onCaret?(point)
            let update = CaretUpdate(position: point, documentID: self.buffer.documentID, cause: cause, timestamp: ProcessInfo.processInfo.systemUptime)
            self.handleInkImpression(update)
            self.onCaretUpdate?(update)
        }
    }
    func configureTypingEffects(_ settings: AtmosphereSettings, reduceMotion: Bool) {
        if settings != typingSettings || reduceMotion != reducedEffects || !enabled { stopInkImpression() }
        typingSettings = settings; reducedEffects = reduceMotion
    }
    private func stopInkImpression() {
        inkTask?.cancel(); inkTask = nil
        (textView.layoutManager as? LetterInkLayoutManager)?.impression = nil
    }
    private func handleInkImpression(_ update: CaretUpdate) {
        let accepted = inkPolicy.accepts(update,reduceMotion:reducedEffects)
        guard enabled, typingSettings.inkImpression, !reducedEffects else { stopInkImpression(); return }
        if TypingEffectPolicy.clears(update.cause) || update.cause == .lineBreak || update.cause == .deletion { stopInkImpression(); return }
        guard accepted, update.cause == .typing, let range = InkImpression.range(in:textView.string,selection:textView.selectedRange(),marked:textView.hasMarkedText()), let manager = textView.layoutManager as? LetterInkLayoutManager else { return }
        inkTask?.cancel()
        inkPulses += 1
        manager.impression = InkImpression(range:range,strength:1)
        inkTask = Task { @MainActor [weak self, weak manager] in
            let start = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                do { try await Task.sleep(for:.milliseconds(25)) } catch { return }
                guard let self, let manager, self.loadedDocumentID == update.documentID, self.isCurrentDocument else { return }
                let age = ProcessInfo.processInfo.systemUptime-start
                if age >= 0.18 { manager.impression = nil; return }
                manager.impression = InkImpression(range:range,strength:InkImpression.strength(age:age))
            }
        }
    }
    func processFocusRequest(_ request: Int) {
        guard request != lastFocusRequest else { return }
        lastFocusRequest = request
        needsFocus = true
        scheduleFocusIfNeeded()
    }
    private func scheduleFocusIfNeeded() {
        guard needsFocus else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.needsFocus, self.enabled,
                  let window = self.textView.window else { return }
            if window.makeFirstResponder(self.textView) {
                self.needsFocus = false
                // Initial SwiftUI sizing can reflow a restored letter after it was loaded.
                self.textView.scrollRangeToVisible(NSRange(location: self.textView.activeInsertionIndex, length: 0))
            }
        }
    }
    func applyTheme(_ theme: Theme, enabled: Bool, letterAppearance: LetterAppearance? = nil) {
        (textView.layoutManager as? LetterInkLayoutManager)?.letterAppearance = letterAppearance
        textView.textColor = letterAppearance?.ink().native ?? NSColor(theme.palette.text)
        textView.insertionPointColor = letterAppearance?.ink().native ?? NSColor(theme.palette.text)
        textView.selectedTextAttributes = [.backgroundColor: NSColor(theme.palette.accent).withAlphaComponent(0.55), .foregroundColor: NSColor(theme.palette.text)]
        let wasEnabled = self.enabled
        self.enabled = enabled
        textView.isEditable = enabled
        textView.isSelectable = enabled
        if !enabled { needsFocus = false; stopInkImpression() }
        else if !wasEnabled { needsFocus = true; scheduleFocusIfNeeded() }
        if !enabled && textView.window?.firstResponder === textView {
            textView.window?.makeFirstResponder(nil)
        }
    }
}

struct NativeWritingEditor: NSViewRepresentable {
    @Environment(\.vesperaLanguage) private var language
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var buffer: EditorBuffer
    var theme: Theme
    var enabled: Bool
    var sound: TypewriterSoundController? = nil
    var letterAppearance: LetterAppearance? = nil
    var typingSettings = AtmosphereSettings()
    var onEscape: (() -> Bool)? = nil
    var onCaretUpdate: (CaretUpdate) -> Void
    func makeCoordinator() -> WritingEditorController { WritingEditorController(buffer: buffer) }
    func makeNSView(context: Context) -> NSScrollView {
        context.coordinator.textView.escapeRequested = onEscape
        context.coordinator.onCaretUpdate = onCaretUpdate
        context.coordinator.onSoundEvent = { [weak sound] event in sound?.handle(event) }
        context.coordinator.applyTheme(theme, enabled: enabled, letterAppearance: letterAppearance)
        context.coordinator.configureTypingEffects(typingSettings, reduceMotion: reduceMotion)
        return context.coordinator.scrollView
    }
    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.textView.setAccessibilityLabel(Localizer.text("Текст письма",language:language))
        context.coordinator.textView.escapeRequested = onEscape
        context.coordinator.onCaretUpdate = onCaretUpdate
        context.coordinator.onSoundEvent = { [weak sound] event in sound?.handle(event) }
        context.coordinator.synchronize(buffer)
        context.coordinator.applyTheme(theme, enabled: enabled, letterAppearance: letterAppearance)
        context.coordinator.configureTypingEffects(typingSettings, reduceMotion: reduceMotion)
        context.coordinator.scheduleCaretReport()
        context.coordinator.processFocusRequest(buffer.focusRequest)
    }
}
