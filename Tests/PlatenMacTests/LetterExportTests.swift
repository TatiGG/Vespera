import XCTest
import AppKit
import PDFKit
@testable import PlatenMac

@MainActor final class LetterExportTests: XCTestCase {
    private func directory() throws -> URL {
        var root = URL(fileURLWithPath:#filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("work/export-tests/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true)
        return url
    }
    private func snapshot(_ text: String, appearance: LetterAppearance? = LetterAppearance(paperStyle:.parchment,inkColor:.wine,frameStyle:.roses)) -> LetterExportSnapshot {
        LetterExportSnapshot(text:text,appearance:appearance,theme:.gothicRomance,title:"Письмо")
    }
    private var longText: String { (1...75).map { "Строка \($0): Russian and English. Дорогой друг, письмо продолжается и переносится на новую строку.\n" }.joined() + "КОНЕЦ END" }
    func testPaginationCoversEveryGlyphWithoutSplittingOrOverflowingLines() throws {
        for text in ["", "Привет Hello 👩🏽‍💻 е\u{301}\n日本語", longText, String(repeating:"W",count:4000),String(repeating:"\n",count:150)] {
            let layout = try LetterExportLayout(snapshot:snapshot(text))
            var end = 0
            for (index,range) in layout.glyphRanges.enumerated() {
                XCTAssertEqual(range.location,end)
                end = NSMaxRange(range)
                let rect = layout.manager.usedRect(for:layout.containers[index])
                XCTAssertLessThanOrEqual(rect.maxY,layout.containers[index].size.height+0.1)
                XCTAssertLessThanOrEqual(rect.maxX,layout.containers[index].size.width+0.1)
            }
            XCTAssertEqual(end,layout.manager.numberOfGlyphs)
            XCTAssertEqual(layout.storage.string,text)
        }
        XCTAssertGreaterThan(try LetterExportLayout(snapshot:snapshot(longText)).pageCount,1)
    }
    func testPDFContainsAllRussianEnglishTextAcrossPages() async throws {
        let layout = try LetterExportLayout(snapshot:snapshot(longText))
        let data = try await layout.pdfData()
        let pdf = try XCTUnwrap(PDFDocument(data:data))
        XCTAssertEqual(pdf.pageCount,layout.pageCount)
        let extracted = try XCTUnwrap(pdf.string)
        func normalized(_ text: String) -> String { text.components(separatedBy:.whitespacesAndNewlines).joined() }
        XCTAssertEqual(normalized(extracted),normalized(longText))
        for index in 0..<pdf.pageCount {
            let page = try XCTUnwrap(pdf.page(at:index))
            XCTAssertEqual(page.bounds(for:.mediaBox).width,LetterExportLayout.pageSize.width,accuracy:0.1)
            XCTAssertTrue(page.string?.isEmpty == false)
            let text = page.string ?? ""
            let selection = try XCTUnwrap(page.selection(for:NSRange(location:0,length:(text as NSString).length)))
            let safeBounds = page.bounds(for:.mediaBox).insetBy(dx:53,dy:53)
            XCTAssertTrue(safeBounds.contains(selection.bounds(for:page)), "PDF text must stay inside page margins")
            XCTAssertEqual(page.bounds(for:.mediaBox).height,LetterExportLayout.pageSize.height,accuracy:0.1)
        }
    }
    func testBlankPDFAndLegacyThemeAppearanceAreSupported() async throws {
        for theme in Theme.allCases {
            let layout = try LetterExportLayout(snapshot:LetterExportSnapshot(text:"",appearance:nil,theme:theme,title:"Empty"))
            let data = try await layout.pdfData()
            XCTAssertEqual(PDFDocument(data:data)?.pageCount,1)
        }
    }
    func testPNGHasA4At300DPIAndPaperColor() throws {
        let layout = try LetterExportLayout(snapshot:snapshot("Привет Hello",appearance:LetterAppearance(paperStyle:.cream)))
        let data = try layout.pngData(page:0,background:layout.background())
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data:data))
        XCTAssertEqual(bitmap.pixelsWide,2480)
        XCTAssertEqual(bitmap.pixelsHigh,3508)
        XCTAssertEqual(Double(bitmap.pixelsWide)/bitmap.size.width*72,300,accuracy:1)
        let color = try XCTUnwrap(bitmap.colorAt(x:bitmap.pixelsWide/2,y:bitmap.pixelsHigh/2)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(color.redComponent,0.7)
        XCTAssertGreaterThan(color.greenComponent,0.6)
    }
    func testTXTIsExactUTF8AndDoesNotChangeSource() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let text = "Русский / English 👩🏽‍💻 е\u{301}\r\n\t日本語\n"
        let source = snapshot(text)
        let url = dir.appendingPathComponent("letter.txt")
        try await LetterExporter.write(snapshot:source,format:.txt,to:url)
        XCTAssertEqual(try Data(contentsOf:url),Data(text.utf8))
        XCTAssertEqual(source.text,text)
    }
    func testMultipagePNGCreatesCompleteNewFolderAndDoesNotOverwriteExistingFolder() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let source = snapshot(String(repeating:"Страница / Page\n",count:70))
        let layout = try LetterExportLayout(snapshot:source)
        XCTAssertGreaterThan(layout.pageCount,1)
        let url = dir.appendingPathComponent("Pages")
        try await LetterExporter.write(snapshot:source,format:.png,to:url,layout:layout)
        let files = try FileManager.default.contentsOfDirectory(at:url,includingPropertiesForKeys:nil)
        XCTAssertEqual(files.count,layout.pageCount)
        for file in files { XCTAssertNotNil(NSBitmapImageRep(data:try Data(contentsOf:file))) }
        let first = try Data(contentsOf:files[0])
        do { try await LetterExporter.write(snapshot:source,format:.png,to:url,layout:layout); XCTFail("Existing folder must be protected") }
        catch { XCTAssertTrue(error is LetterExportError) }
        XCTAssertEqual(try Data(contentsOf:files[0]),first)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath:dir.path).contains { $0.hasPrefix(".platen-export-") })
    }
    func testSinglePNGAndPDFUseFilesAndErrorsPropagate() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let source = snapshot("Письмо Letter")
        for format in [LetterExportFormat.pdf,.png] {
            let url = dir.appendingPathComponent("letter.\(format.rawValue)")
            try await LetterExporter.write(snapshot:source,format:format,to:url)
            XCTAssertGreaterThan(try Data(contentsOf:url).count,100)
        }
        let blocking = dir.appendingPathComponent("file")
        try Data("keep".utf8).write(to:blocking)
        do { try await LetterExporter.write(snapshot:source,format:.txt,to:blocking.appendingPathComponent("fail.txt")); XCTFail("I/O error must propagate") } catch { }
        XCTAssertEqual(try Data(contentsOf:blocking),Data("keep".utf8))
    }
    func testExportDoesNotRewriteLibraryOrDocumentState() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let library = LibrarySession(repository:LibraryRepository(directory:dir))
        library.draft.buffer.text = "Исходное письмо 👩🏽‍💻"
        library.draft.buffer.letterAppearance = LetterAppearance(paperStyle:.burgundy,inkColor:.gold,frameStyle:.victorian)
        XCTAssertTrue(library.draft.flush())
        let before = try Data(contentsOf:library.repository.fileURL)
        let selection = library.draft.buffer.selection
        let source = snapshot(library.draft.buffer.text,appearance:library.draft.buffer.letterAppearance)
        for format in LetterExportFormat.allCases { try await LetterExporter.write(snapshot:source,format:format,to:dir.appendingPathComponent("export.\(format.rawValue)")) }
        XCTAssertEqual(try Data(contentsOf:library.repository.fileURL),before)
        XCTAssertEqual(library.draft.buffer.selection,selection)
        XCTAssertEqual(library.draft.buffer.text,source.text)
        XCTAssertEqual(library.draft.buffer.letterAppearance,source.appearance)
    }
    func testLibraryCannotBeChosenAsExportDestination() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let url = dir.appendingPathComponent("Library.json")
        let original = Data("original library".utf8)
        try original.write(to:url)
        do {
            try await LetterExporter.write(snapshot:snapshot("Export"),format:.txt,to:url,protectedSource:url)
            XCTFail("Library overwrite must be rejected")
        } catch { XCTAssertTrue(error is LetterExportError) }
        XCTAssertEqual(try Data(contentsOf:url),original)
    }
    func testCancelledExportCreatesNoFiles() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let source = snapshot(longText)
        let task = Task { @MainActor in try await LetterExporter.write(snapshot:source,format:.pdf,to:dir.appendingPathComponent("cancelled.pdf")) }
        task.cancel()
        do { try await task.value; XCTFail("Cancellation must propagate") } catch is CancellationError { } catch { XCTFail("\(error)") }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath:dir.path).isEmpty)
    }
    func testFileNameCannotContainPathSeparators() {
        XCTAssertEqual(LetterExporter.suggestedName("../A/B:C\\D\nE"),".. A B C D E")
        XCTAssertEqual(LetterExporter.suggestedName(".."),"Письмо")
    }
}
