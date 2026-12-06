import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct LetterExportSnapshot {
    let text: String
    let appearance: LetterAppearance?
    let theme: Theme
    let title: String
}
enum LetterExportFormat: String, CaseIterable {
    case pdf, png, txt
    var title: String { switch self { case .pdf: return "PDF с оформлением…"; case .png: return "PNG с оформлением…"; case .txt: return "TXT без оформления…" } }
    var contentType: UTType { switch self { case .pdf: return .pdf; case .png: return .png; case .txt: return .plainText } }
}
enum LetterExportError: LocalizedError {
    case rendering, pagination, directoryExists, sourceDestination
    var errorDescription: String? {
        switch self {
        case .sourceDestination: return "Выберите другой путь: файл библиотеки нельзя заменить экспортом."
        case .rendering: return "Не удалось подготовить изображение письма. Файл не сохранён."
        case .pagination: return "Не удалось разместить весь текст на страницах. Файл не сохранён."
        case .directoryExists: return "Для страниц PNG выберите новое имя папки. Существующая папка не изменена."
        }
    }
}

/// Fixed A4 page; TextKit handles Unicode, fallback fonts, wrapping, and line boundaries.
@MainActor final class LetterExportLayout {
    static let pageSize = CGSize(width: 595.28, height: 841.89)
    static let margin: CGFloat = 54
    let storage: NSTextStorage
    let manager = LetterInkLayoutManager()
    private(set) var containers: [NSTextContainer] = []
    private(set) var glyphRanges: [NSRange] = []
    let snapshot: LetterExportSnapshot
    var pageCount: Int { containers.count }
    init(snapshot: LetterExportSnapshot) throws {
        self.snapshot = snapshot
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        paragraph.lineBreakMode = .byWordWrapping
        storage = NSTextStorage(string: snapshot.text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular),
            .foregroundColor: snapshot.appearance?.ink().native ?? NSColor(snapshot.theme.palette.text),
            .paragraphStyle: paragraph
        ])
        storage.addLayoutManager(manager)
        manager.letterAppearance = snapshot.appearance
        manager.allowsNonContiguousLayout = false
        var end = 0
        repeat {
            let container = NSTextContainer(size: CGSize(width: Self.pageSize.width - Self.margin*2, height: Self.pageSize.height - Self.margin*2))
            container.lineFragmentPadding = 0
            manager.addTextContainer(container)
            manager.ensureLayout(for: container)
            let range = manager.glyphRange(for: container)
            guard range.location == end, range.length > 0 || snapshot.text.isEmpty else { throw LetterExportError.pagination }
            containers.append(container)
            glyphRanges.append(range)
            end = NSMaxRange(range)
        } while end < manager.numberOfGlyphs
    }
    func background() throws -> CGImage {
        let paper = AnyView(Group {
            if let appearance = snapshot.appearance { LetterPaperSurface(appearance: appearance) }
            else { PaperSurface().environment(\.platenTheme, snapshot.theme) }
        })
        let renderer = ImageRenderer(content: ZStack {
            paper
            LetterFrameView(style: snapshot.appearance?.frameStyle ?? .none, dark: snapshot.appearance?.paperStyle.dark ?? true, preview: true)
        }.frame(width:Self.pageSize.width,height:Self.pageSize.height))
        renderer.scale = 2
        guard let image = renderer.cgImage else { throw LetterExportError.rendering }
        return image
    }
    func draw(page: Int, context: CGContext, background: CGImage) {
        let size = Self.pageSize
        context.saveGState()
        context.draw(background, in: CGRect(origin: .zero,size:size))
        context.translateBy(x:0,y:size.height)
        context.scaleBy(x:1,y:-1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext:context,flipped:true)
        let origin = CGPoint(x:Self.margin,y:Self.margin)
        manager.drawBackground(forGlyphRange:glyphRanges[page],at:origin)
        manager.drawGlyphs(forGlyphRange:glyphRanges[page],at:origin)
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }
    func pdfData() async throws -> Data {
        let bytes = NSMutableData()
        var rect = CGRect(origin:.zero,size:Self.pageSize)
        guard let consumer = CGDataConsumer(data:bytes), let context = CGContext(consumer:consumer,mediaBox:&rect,nil) else { throw LetterExportError.rendering }
        let background = try background()
        for page in containers.indices {
            try Task.checkCancellation()
            context.beginPDFPage(nil)
            draw(page:page,context:context,background:background)
            context.endPDFPage()
            await Task.yield()
        }
        context.closePDF()
        return bytes as Data
    }
    // A4 at 300 dpi: about 2480 × 3508 pixels, one page at a time.
    func pngData(page: Int, background: CGImage) throws -> Data {
        let scale: CGFloat = 300/72
        let width = Int((Self.pageSize.width*scale).rounded()), height = Int((Self.pageSize.height*scale).rounded())
        guard let context = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { throw LetterExportError.rendering }
        context.scaleBy(x:CGFloat(width)/Self.pageSize.width,y:CGFloat(height)/Self.pageSize.height)
        draw(page:page,context:context,background:background)
        guard let image = context.makeImage() else { throw LetterExportError.rendering }
        let bitmap = NSBitmapImageRep(cgImage:image)
        bitmap.size = Self.pageSize
        guard let data = bitmap.representation(using:.png,properties:[:]) else { throw LetterExportError.rendering }
        return data
    }
}

@MainActor enum LetterExporter {
    static func suggestedName(_ title: String) -> String {
        let safe = title.components(separatedBy:CharacterSet(charactersIn:"/:\\\n\r\0")).joined(separator:" ").trimmingCharacters(in:.whitespacesAndNewlines)
        return safe.isEmpty || safe == "." || safe == ".." ? Localizer.current("Письмо") : String(safe.prefix(100))
    }
    /// Multi-page PNG is staged next to its destination and published only when every page succeeds.
    static func write(snapshot: LetterExportSnapshot, format: LetterExportFormat, to url: URL, layout supplied: LetterExportLayout? = nil, protectedSource: URL? = nil) async throws {
        try Task.checkCancellation()
        if let protectedSource, url.standardizedFileURL.resolvingSymlinksInPath() == protectedSource.standardizedFileURL.resolvingSymlinksInPath() { throw LetterExportError.sourceDestination }
        if format == .txt { try Data(snapshot.text.utf8).write(to:url,options:.atomic); return }
        let layout = try supplied ?? LetterExportLayout(snapshot:snapshot)
        if format == .pdf {
            let data = try await layout.pdfData()
            try Task.checkCancellation()
            try data.write(to:url,options:.atomic)
        } else if layout.pageCount == 1 {
            let data = try layout.pngData(page:0,background:layout.background())
            try Task.checkCancellation()
            try data.write(to:url,options:.atomic)
        } else {
            let files = FileManager.default
            guard !files.fileExists(atPath:url.path) else { throw LetterExportError.directoryExists }
            let staging = url.deletingLastPathComponent().appendingPathComponent(".platen-export-\(UUID().uuidString)",isDirectory:true)
            try files.createDirectory(at:staging,withIntermediateDirectories:false)
            defer { try? files.removeItem(at:staging) }
            let background = try layout.background()
            for page in 0..<layout.pageCount {
                try Task.checkCancellation()
                let data = try layout.pngData(page:page,background:background)
                try data.write(to:staging.appendingPathComponent(String(format:"page-%03d.png",page+1)),options:.atomic)
                await Task.yield()
            }
            try Task.checkCancellation()
            try files.moveItem(at:staging,to:url)
        }
    }
    static func chooseDestination(format: LetterExportFormat, title: String, pages: Int) async -> URL? {
        let panel = NSSavePanel()
        let multiple = format == .png && pages > 1
        panel.title = Localizer.current("Сохранить письмо")
        panel.prompt = Localizer.current("Сохранить")
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = suggestedName(title) + (multiple ? " PNG" : "." + format.rawValue)
        if multiple {
            panel.message = Localizer.current("\(pages) страниц PNG, 300 dpi. Укажите имя новой папки для всех страниц.")
        } else {
            panel.allowedContentTypes = [format.contentType]
            panel.allowsOtherFileTypes = false
        }
        return await withCheckedContinuation { continuation in
            let completion: (NSApplication.ModalResponse) -> Void = { response in continuation.resume(returning:response == .OK ? panel.url : nil) }
            if let window = NSApp.keyWindow { panel.beginSheetModal(for:window,completionHandler:completion) }
            else { panel.begin(completionHandler:completion) }
        }
    }
}
