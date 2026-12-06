import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Diagnostic capture of the actual EditorView and programmatic NSTextView edits; not physical typing.
@MainActor enum MechanicalCarriageProof {
    static func write(to directory: URL) async throws {
        try await CarriageGalleryProof.write(to:directory)
        let models = HStack(spacing:90) {
            ForEach(CarriageModel.allCases) { model in
                VStack(spacing:18) {
                    CarriageBody(model:model,reduceMotion:true).scaleEffect(2).frame(width:292,height:172)
                    Text(model.title).font(.system(size:16,design:.monospaced)).foregroundStyle(Color(hex:0xE4D5BE))
                }
            }
        }.frame(width:780,height:270).background(Color(hex:0x171416))
        try await CarriageGalleryProof.render(AnyView(models),name:"carriage-models",size:CGSize(width:780,height:270),to:directory)
        for model in CarriageModel.allCases { try await capture(model:model,to:directory.appendingPathComponent("typing-\(model.rawValue).gif")) }
    }
    private static func findEditor(_ view: NSView) -> WritingTextView? {
        if let editor = view as? WritingTextView { return editor }
        for child in view.subviews { if let editor = findEditor(child) { return editor } }
        return nil
    }
    private static func capture(model: CarriageModel, to file: URL) async throws {
        let store = ThemeStore(defaults:MemoryAppearancePreferences()); store.selectCarriage(model)
        let buffer = EditorBuffer(text:"")
        let languages = LanguageStore(preferences:MemoryAppearancePreferences())
        let size = CGSize(width:680,height:620)
        let view = EditorView(previewLight:true,appearance:store,buffer:buffer).vesperaLocalized(store:languages)
        let host = NSHostingView(rootView:view.frame(width:size.width,height:size.height))
        host.frame = CGRect(origin:.zero,size:size)
        let window = NSWindow(contentRect:host.frame,styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = host; defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded(); try await Task.sleep(for:.milliseconds(160))
        guard let editor = findEditor(host), let gif = CGImageDestinationCreateWithURL(file as CFURL,UTType.gif.identifier as CFString,116,nil) else { throw LetterExportError.rendering }
        window.makeFirstResponder(editor)
        CGImageDestinationSetProperties(gif,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
        let characters = Array("Привет Hello")
        let tail = Array("Я здесь")
        for frame in 0..<116 {
            if frame >= 4, frame <= 48, (frame-4)%4 == 0 {
                editor.insertText(String(characters[(frame-4)/4]),replacementRange:NSRange(location:NSNotFound,length:0))
            }
            if frame == 52 { editor.deleteBackward(nil) }
            if frame == 56 { editor.insertText("o",replacementRange:NSRange(location:NSNotFound,length:0)) }
            if frame == 60 { editor.insertNewline(nil) }
            if frame >= 66, frame <= 90, (frame-66)%4 == 0 {
                editor.insertText(String(tail[(frame-66)/4]),replacementRange:NSRange(location:NSNotFound,length:0))
            }
            if frame == 94 { editor.insertText("\nВставка нескольких слов",replacementRange:NSRange(location:NSNotFound,length:0)) }
            if frame == 100 { editor.moveLeft(nil) }
            if frame == 104 { editor.breakUndoCoalescing(); editor.undo(nil) }
            if frame == 108 { editor.redo(nil) }
            try await Task.sleep(for:.milliseconds(30))
            host.layoutSubtreeIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds) else { throw LetterExportError.rendering }
            host.cacheDisplay(in:host.bounds,to:bitmap)
            guard let image = bitmap.cgImage else { throw LetterExportError.rendering }
            CGImageDestinationAddImage(gif,image,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:1.0/15.0]] as CFDictionary)
            try await Task.sleep(for:.milliseconds(36))
        }
        guard CGImageDestinationFinalize(gif) else { throw LetterExportError.rendering }
    }
}
