import AppKit
import SwiftUI

/// Native keyboard/AX accessible action; it shares the menu's About entry point.
final class AboutInformationControl: NSButton {
    var openAbout: () -> Void = { AppBrand.showAbout() }
    override var acceptsFirstResponder: Bool { isEnabled }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
    override var intrinsicContentSize: NSSize { NSSize(width:44,height:34) }
    override init(frame: NSRect) {
        super.init(frame:frame)
        title = ""; isBordered = false; imagePosition = .imageOnly
        imageScaling = .scaleProportionallyDown
        setButtonType(.momentaryPushIn)
        target = self; action = #selector(activateAbout(_:))
        focusRingType = .exterior
        setAccessibilityIdentifier("vespera.about.info")
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    @objc private func activateAbout(_ sender: Any?) { openAbout() }
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command,.control,.option]).isEmpty, [UInt16(49),36,76].contains(event.keyCode) { performClick(nil) }
        else { super.keyDown(with:event) }
    }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }; performClick(nil); return true
    }
    func configure(language: AppLanguage,tint: NSColor) {
        let label = Localizer.text("О Vespera",language:language)
        image = NSImage(systemSymbolName:"info.circle",accessibilityDescription:label)?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize:18,weight:.regular))
        contentTintColor = tint
        toolTip = label
        setAccessibilityLabel(label)
    }
}
struct AboutInformationButton: NSViewRepresentable {
    @Environment(\.vesperaLanguage) private var language
    let tint: NSColor
    func makeNSView(context: Context) -> AboutInformationControl { AboutInformationControl(frame:.zero) }
    func updateNSView(_ view: AboutInformationControl,context: Context) { view.configure(language:language,tint:tint) }
}
