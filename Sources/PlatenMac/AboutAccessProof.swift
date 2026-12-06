import AppKit
import SwiftUI

/// Programmatic actions in the real hosted editor, not an assertion of physical mouse input.
@MainActor enum AboutAccessProof {
    static func findButton(_ view: NSView) -> AboutInformationControl? {
        if let button = view as? AboutInformationControl { return button }
        for child in view.subviews { if let button = findButton(child) { return button } }
        return nil
    }
    static func capture(_ view: NSView,to url: URL) throws {
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw LetterExportError.rendering }
        view.cacheDisplay(in:view.bounds,to:bitmap)
        guard let data = bitmap.representation(using:.png,properties:[:]) else { throw LetterExportError.rendering }
        try data.write(to:url)
    }
    static func write(to directory: URL) async throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        var results: [[String:Any]] = []
        for language in AppLanguage.allCases {
            let languages = LanguageStore(preferences:MemoryAppearancePreferences()); languages.language = language
            for size in [CGSize(width:680,height:620),CGSize(width:1200,height:800)] {
                let buffer = EditorBuffer(text:"")
                let host = NSHostingView(rootView:EditorView(previewLight:true,appearance:ThemeStore(defaults:MemoryAppearancePreferences()),buffer:buffer).vesperaLocalized(store:languages).frame(width:size.width,height:size.height))
                host.frame = CGRect(origin:.zero,size:size)
                let window = NSWindow(contentRect:host.frame,styleMask:[.borderless],backing:.buffered,defer:false)
                window.contentView = host; defer { window.contentView = nil }
                host.layoutSubtreeIfNeeded(); try await Task.sleep(for:.milliseconds(140))
                guard let button = findButton(host) else { throw LetterExportError.rendering }
                try capture(host,to:directory.appendingPathComponent("editor-\(language.rawValue)-\(Int(size.width))x\(Int(size.height)).png"))
                if language == .ru, size.width == 1200 {
                    let original = buffer.text
                    button.performClick(nil) // Production default calls AppBrand.showAbout, just like the menu command.
                    try await Task.sleep(for:.milliseconds(100))
                    guard let about = AboutVesperaWindow.shared.window,let content = about.contentView else { throw LetterExportError.rendering }
                    try capture(content,to:directory.appendingPathComponent("about-opened-by-info.png"))
                    if let frame = content.superview { try? capture(frame,to:directory.appendingPathComponent("about-opened-window.png")) }
                    let wasVisible = about.isVisible
                    about.close()
                    AppBrand.showAbout() // Same entry point used by the system menu.
                    let sameWindow = AboutVesperaWindow.shared.window === about
                    results.append(["nativePerformClick":true,"sameWindowAfterCloseAndMenuEntry":sameWindow,"nsWindowReportedVisible":wasVisible,"textUnchanged":buffer.text == original,"physicalInput":false])
                    about.close()
                }
            }
            for size in [CGSize(width:460,height:420),CGSize(width:560,height:640)] {
                try await CarriageGalleryProof.render(AnyView(AboutVesperaView().vesperaLocalized(store:languages)),name:"about-\(language.rawValue)-\(Int(size.width))x\(Int(size.height))",size:size,to:directory)
                try await CarriageGalleryProof.render(AnyView(AboutVesperaView(licensesInitiallyExpanded:true).vesperaLocalized(store:languages)),name:"licenses-\(language.rawValue)-\(Int(size.width))x\(Int(size.height))",size:size,to:directory)
            }
        }
        try JSONSerialization.data(withJSONObject:results,options:[.prettyPrinted,.sortedKeys]).write(to:directory.appendingPathComponent("ACTION-CHECK.json"))
    }
}
