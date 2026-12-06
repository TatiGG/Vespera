import AppKit
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import Darwin

/// Offscreen visual proof, not an application effect or a document export.
@MainActor enum AtmosphereProof {
    static func write(to directory: URL) async throws {
        let store = ThemeStore(defaults:MemoryAppearancePreferences())
        store.atmosphere.movement = .normal
        let buffer = EditorBuffer(text:"Письмо остаётся неподвижным. A quiet evening.")
        func view(_ time: Double) -> AnyView {
            AnyView(EditorView(previewLight:true,appearance:store,buffer:buffer,decorationPreviewTime:time).frame(width:680,height:620))
        }
        let host = NSHostingView(rootView:view(43))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:680,height:620),styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(100))
        let url = directory.appendingPathComponent("rose-motion-detail.gif")
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL,UTType.gif.identifier as CFString,70,nil) else { throw LetterExportError.rendering }
        CGImageDestinationSetProperties(destination,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
        let start = ProcessInfo.processInfo.systemUptime
        let cpu = clock()
        for frame in 0..<70 {
            host.rootView = view(43+Double(frame)/10)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for:.milliseconds(16))
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds) else { throw LetterExportError.rendering }
            host.cacheDisplay(in:host.bounds,to:bitmap)
            let scale = CGFloat(bitmap.pixelsWide)/680
            guard let image = bitmap.cgImage?.cropping(to:CGRect(x:0,y:110*scale,width:52*scale,height:350*scale)) else { throw LetterExportError.rendering }
            CGImageDestinationAddImage(destination,image,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:0.1]] as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else { throw LetterExportError.rendering }
        let seconds = Double(clock()-cpu)/Double(CLOCKS_PER_SEC)
        let metrics: [String:Any] = ["frames":70,"wallSeconds":ProcessInfo.processInfo.systemUptime-start,"processCPUSeconds":seconds,"cpuMillisecondsPerOffscreenFrame":seconds/70*1000,"note":"Offscreen full-editor rendering plus GIF encoding, not a live idle CPU or memory profile. The GIF loops a single seven-second petal event; real petals are much rarer."]
        try JSONSerialization.data(withJSONObject:metrics,options:[.prettyPrinted,.sortedKeys]).write(to:directory.appendingPathComponent("PROOF-PERFORMANCE.json"),options:.atomic)
    }
}
