import XCTest
import AppKit
import PDFKit
import SwiftUI
@testable import PlatenMac

@MainActor final class LetterActionsTests: XCTestCase {
    private func directory() throws -> URL {
        var root = URL(fileURLWithPath:#filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("work/letter-actions-tests/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true)
        return url
    }
    private func snapshot(_ text: String) -> LetterExportSnapshot {
        LetterExportSnapshot(text:text,appearance:LetterAppearance(paperStyle:.parchment,inkColor:.wine,frameStyle:.roses),theme:.gothicRomance,title:"Моё / письмо: 🌹")
    }
    func testNativeMenuHasOnlyThreeFormatsAndRoutesEveryAction() throws {
        _ = NSApplication.shared
        var saved: [LetterExportFormat] = [], shared: [LetterExportFormat] = [], copied = 0
        let anchor = NSView()
        let actions = LetterMenuActions(save:{ saved.append($0) },copyText:{ copied += 1 },share:{ format,view in XCTAssertTrue(view === anchor); shared.append(format) })
        actions.anchor = anchor
        let menu = LetterActionMenu.make(actions:actions)
        let rows = menu.items.dropFirst().filter { !$0.isSeparatorItem }
        XCTAssertEqual(rows.map(\.title),["Сохранить","Скопировать текст","Поделиться"])
        let saveMenu = try XCTUnwrap(rows.first?.submenu), shareMenu = try XCTUnwrap(rows.last?.submenu)
        XCTAssertEqual(saveMenu.items.map(\.title),["PNG (.png)","PDF (.pdf)","Текст (.txt)"])
        XCTAssertEqual(shareMenu.items.map(\.title),saveMenu.items.map(\.title))
        for item in saveMenu.items + [rows[1]] + shareMenu.items {
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action),to:item.target,from:item))
        }
        XCTAssertEqual(saved,[.png,.pdf,.txt]); XCTAssertEqual(shared,saved); XCTAssertEqual(copied,1)
    }
    func testCopyPassesEntireUnicodeTextAndReportsFailure() throws {
        let text = "Привет Hello 👩🏽‍💻 е\u{301}\nВторая строка\n"
        var captured: String?
        try LetterClipboard.copy(text) { captured = $0; return true }
        XCTAssertEqual(captured,text)
        XCTAssertThrowsError(try LetterClipboard.copy(text,writer:{ _ in false })) { error in
            XCTAssertEqual(error.localizedDescription,LetterTransferError.clipboard.localizedDescription)
        }
        try LetterClipboard.copy("") { XCTAssertEqual($0,""); return true }
    }
    func testSharedTXTIsUTF8AndCleanupPreservesOtherShares() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at:root) }
        let text = "Привет Hello 👩🏽‍💻 е\u{301}\n\nКонец"
        let first = try await LetterShareFiles.prepare(snapshot:snapshot(text),format:.txt,root:root)
        let second = try await LetterShareFiles.prepare(snapshot:snapshot("Другое письмо"),format:.txt,root:root)
        XCTAssertNotEqual(first.directory,second.directory)
        XCTAssertEqual(first.items.count,1)
        XCTAssertEqual(first.items[0].pathExtension,"txt")
        XCTAssertEqual(try Data(contentsOf:first.items[0]),Data(text.utf8))
        XCTAssertEqual(first.items[0].deletingLastPathComponent(),first.directory)
        first.remove(); first.remove()
        XCTAssertFalse(FileManager.default.fileExists(atPath:first.directory.path))
        XCTAssertEqual(try String(contentsOf:second.items[0],encoding:.utf8),"Другое письмо")
        second.remove()
    }
    func testSharedPDFIncludesUnicodeAndPreservesSnapshot() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at:root) }
        let original = snapshot("Привет Hello\nОформленное письмо")
        let files = try await LetterShareFiles.prepare(snapshot:original,format:.pdf,root:root)
        defer { files.remove() }
        XCTAssertEqual(files.items.count,1)
        XCTAssertEqual(files.items[0].pathExtension,"pdf")
        let pdf = try XCTUnwrap(PDFDocument(url:files.items[0]))
        XCTAssertTrue(pdf.string?.contains("Привет Hello") == true)
        XCTAssertTrue(pdf.string?.contains("Оформленное письмо") == true)
        XCTAssertEqual(original.text,"Привет Hello\nОформленное письмо")
        XCTAssertEqual(original.appearance?.frameStyle,.roses)
    }
    func testSharedPNGHas300DPIAndMultiplePagesAreFilesInOrder() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at:root) }
        let text = String(repeating:"Строка письма. Russian and English.\n",count:70)
        let original = snapshot(text), layout = try LetterExportLayout(snapshot:snapshot(text))
        XCTAssertGreaterThan(layout.pageCount,1)
        let files = try await LetterShareFiles.prepare(snapshot:original,format:.png,root:root)
        defer { files.remove() }
        XCTAssertEqual(files.items.count,layout.pageCount)
        for (index,url) in files.items.enumerated() {
            XCTAssertEqual(url.lastPathComponent,String(format:"page-%03d.png",index+1))
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data:Data(contentsOf:url)))
            XCTAssertEqual(bitmap.pixelsWide,2480)
            XCTAssertEqual(bitmap.pixelsHigh,3508)
        }
        XCTAssertEqual(original.text,text)
    }
    func testShareCancellationCleansUnpublishedFiles() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at:root) }
        let task = Task { try await LetterShareFiles.prepare(snapshot:snapshot("Отмена"),format:.pdf,root:root) }
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled share must not return files") }
        catch is CancellationError { }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:root.path),[])
    }
    func testShareFailureCannotOverwriteExistingFiles() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at:root) }
        let blocked = root.appendingPathComponent("blocked")
        let bytes = Data("Существующий файл".utf8)
        try bytes.write(to:blocked)
        do { _ = try await LetterShareFiles.prepare(snapshot:snapshot("Письмо"),format:.txt,root:blocked); XCTFail("A file is not a directory") }
        catch { XCTAssertEqual(try Data(contentsOf:blocked),bytes) }
    }
    func testNativeActionButtonRemainsAvailableInBothThemesAndWindowSizes() async throws {
        _ = NSApplication.shared
        for theme in Theme.allCases {
            for size in [CGSize(width:1280,height:900),CGSize(width:680,height:620)] {
                let store = ThemeStore(defaults:MemoryAppearancePreferences()); store.theme = theme
                let host = NSHostingView(rootView:EditorView(previewLight:true,appearance:store).frame(width:size.width,height:size.height))
                let window = NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.borderless],backing:.buffered,defer:false)
                window.contentView = host
                defer { window.contentView = nil }
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for:.milliseconds(50))
                func buttons(_ view: NSView) -> [NSPopUpButton] {
                    (view as? NSPopUpButton).map { [$0] } ?? view.subviews.flatMap(buttons)
                }
                let button = try XCTUnwrap(buttons(host).first { $0.menu?.items.contains(where:{$0.title == "Сохранить"}) == true })
                if let destination = ProcessInfo.processInfo.environment["VESPERA_SAVE_PROOF_DIRECTORY"] {
                    try await Task.sleep(for:.milliseconds(250))
                    host.needsDisplay = true
                    let directory = URL(fileURLWithPath:destination)
                    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
                    let name = "save-\(theme.rawValue)-\(Int(size.width))x\(Int(size.height))"
                    let metadata: [String:Any] = ["buttonTitle":button.title,"firstItemTitle":button.item(at:0)?.title ?? "nil","buttonImage":button.image != nil,"firstItemImage":button.item(at:0)?.image != nil]
                    try JSONSerialization.data(withJSONObject:metadata,options:[.prettyPrinted,.sortedKeys]).write(to:directory.appendingPathComponent(name+".json"))
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in:host.bounds))
                    host.cacheDisplay(in:host.bounds,to:bitmap)
                    try XCTUnwrap(bitmap.representation(using:.png,properties:[:])).write(to:directory.appendingPathComponent(name+".png"))
                }
                XCTAssertTrue(button.isEnabled)
                XCTAssertEqual(button.title,"")
                XCTAssertEqual(button.item(at:0)?.title,"")
                XCTAssertNotNil(button.item(at:0)?.image)
                XCTAssertNotNil(button.image)
                XCTAssertGreaterThanOrEqual(button.bounds.width,32)
                XCTAssertGreaterThanOrEqual(button.bounds.height,30)
                XCTAssertTrue(button.menu?.items.contains(where:{$0.title == "Поделиться"}) == true)
            }
        }
    }
    func testDismissingSystemPickerCleansFilesAndCompletesOnce() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at:root) }
        let files = try await LetterShareFiles.prepare(snapshot:snapshot("Отмена меню"),format:.txt,root:root)
        var completions = 0
        let session = LetterSharePresentation(files:files) { error in XCTAssertNil(error); completions += 1 }
        let picker = NSSharingServicePicker(items:files.items)
        session.sharingServicePicker(picker,didChoose:nil)
        session.sharingServicePicker(picker,didChoose:nil)
        XCTAssertEqual(completions,1)
        XCTAssertFalse(FileManager.default.fileExists(atPath:files.directory.path))
    }
    func testChosenServiceKeepsFilesUntilCompletion() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at:root) }
        let files = try await LetterShareFiles.prepare(snapshot:snapshot("Вложение"),format:.txt,root:root)
        var completions = 0
        let session = LetterSharePresentation(files:files) { error in XCTAssertNil(error); completions += 1 }
        let service = NSSharingService(title:"Test only",image:NSImage(size:NSSize(width:16,height:16)),alternateImage:nil) { XCTFail("Never execute a service in this test") }
        let picker = NSSharingServicePicker(items:files.items)
        XCTAssertTrue(session.sharingServicePicker(picker,delegateFor:service) === session)
        session.sharingServicePicker(picker,didChoose:service)
        XCTAssertTrue(FileManager.default.fileExists(atPath:files.items[0].path))
        XCTAssertEqual(completions,0)
        session.sharingService(service,didShareItems:files.items)
        XCTAssertEqual(completions,1)
        XCTAssertFalse(FileManager.default.fileExists(atPath:files.directory.path))
    }
    func testServiceErrorCleansFilesAndReportsError() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at:root) }
        let files = try await LetterShareFiles.prepare(snapshot:snapshot("Ошибка"),format:.txt,root:root)
        var failure: NSError?
        let session = LetterSharePresentation(files:files) { failure = $0 as NSError? }
        let service = NSSharingService(title:"Test only",image:NSImage(size:NSSize(width:16,height:16)),alternateImage:nil) { XCTFail("Never execute a service in this test") }
        session.sharingService(service,didFailToShareItems:files.items,error:CocoaError(.fileReadNoSuchFile))
        XCTAssertEqual(failure?.code,NSFileReadNoSuchFileError)
        XCTAssertFalse(FileManager.default.fileExists(atPath:files.directory.path))
    }
    func testCancellingChosenServiceIsNotReportedAsFailure() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at:root) }
        let files = try await LetterShareFiles.prepare(snapshot:snapshot("Отмена службы"),format:.txt,root:root)
        var completed = false
        let session = LetterSharePresentation(files:files) { error in XCTAssertNil(error); completed = true }
        let service = NSSharingService(title:"Test only",image:NSImage(size:NSSize(width:16,height:16)),alternateImage:nil) { XCTFail("Never execute a service in this test") }
        session.sharingService(service,didFailToShareItems:files.items,error:CocoaError(.userCancelled))
        XCTAssertTrue(completed)
        XCTAssertFalse(FileManager.default.fileExists(atPath:files.directory.path))
    }

}
