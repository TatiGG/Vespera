import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Exercises the actual NSTextView input path offscreen. No library, audio, or document writes.
@MainActor enum TypingEffectsProof {
    static func write(to directory: URL) async throws {
        let store = ThemeStore(defaults:MemoryAppearancePreferences())
        store.atmosphere.rosesAnimated = false
        let buffer = EditorBuffer()
        let host = NSHostingView(rootView:EditorView(previewLight:true,appearance:store,buffer:buffer).frame(width:680,height:620))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:680,height:620),styleMask:[.titled],backing:.buffered,defer:false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(150))
        guard let text = window.firstResponder as? WritingTextView else { throw LetterExportError.rendering }
        let url = directory.appendingPathComponent("typing-effects.gif")
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL,UTType.gif.identifier as CFString,64,nil) else { throw LetterExportError.rendering }
        CGImageDestinationSetProperties(destination,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
        let characters = Array("Тихо. A")
        for frame in 0..<64 {
            if frame.isMultiple(of:8), frame/8 < characters.count {
                text.insertText(String(characters[frame/8]),replacementRange:NSRange(location:NSNotFound,length:0))
            }
            try await Task.sleep(for:.milliseconds(80))
            host.layoutSubtreeIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds) else { throw LetterExportError.rendering }
            host.cacheDisplay(in:host.bounds,to:bitmap)
            if frame == 16 {
                try bitmap.representation(using:.png,properties:[:])!.write(to:directory.appendingPathComponent("typing-editor-small.png"),options:.atomic)
            }
            let scale = CGFloat(bitmap.pixelsWide)/680
            guard let image = bitmap.cgImage?.cropping(to:CGRect(x:15*scale,y:410*scale,width:650*scale,height:185*scale)) else { throw LetterExportError.rendering }
            CGImageDestinationAddImage(destination,image,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:0.08]] as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else { throw LetterExportError.rendering }
    }
}
