import XCTest
import SwiftUI
import AppKit
@testable import PlatenMac

final class LetterDocumentTests: XCTestCase {
    private func directory() throws -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent("work/letter-document-tests/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
    func testOldRecordDecodesWithOriginalContentAndNoAppearance() throws {
        let now = Date(timeIntervalSince1970: 1700)
        let record = DraftRecord(id: UUID(), createdAt: now, modifiedAt: now, text:"Старое письмо 👩🏽‍💻\nEnglish", selectionLocation:4, selectionLength:2)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String:Any])
        json.removeValue(forKey:"letterAppearance")
        let data = try JSONSerialization.data(withJSONObject:json)
        let decoded = try JSONDecoder().decode(DraftRecord.self,from:data)
        XCTAssertEqual(decoded,record)
        XCTAssertNil(decoded.letterAppearance)
    }
    func testPartialAndUnknownAppearanceValuesHaveSafeDefaults() throws {
        let data = Data(#"{"paperStyle":"future-paper","inkColor":"future-ink","inkIntensity":-10,"agingIntensity":8,"frameStyle":"future-frame"}"#.utf8)
        let decoded = try JSONDecoder().decode(LetterAppearance.self,from:data)
        XCTAssertEqual(decoded.paperStyle,.charcoal)
        XCTAssertEqual(decoded.inkColor,.wine)
        XCTAssertEqual(decoded.frameStyle,.none)
        XCTAssertEqual(decoded.inkIntensity,0.4)
        XCTAssertEqual(decoded.agingIntensity,1)
        XCTAssertEqual(try JSONDecoder().decode(LetterAppearance.self,from:Data("{}".utf8)),LetterAppearance())
    }
    @MainActor func testAppearanceOnlyEditsAreSavedAndRestoredOnImmediateClose() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let store = AtomicDraftStore(directory:dir)
        let draft = DraftSession(store:store,debounceDelay:.seconds(60))
        draft.buffer.text = "Русский English 🌹"
        XCTAssertTrue(draft.flush())
        let text = draft.buffer.text, selection = draft.buffer.selection
        let appearance = LetterAppearance(paperStyle:.parchment,inkColor:.gold,inkIntensity:0.73,agingIntensity:0.8,frameStyle:.victorian)
        draft.buffer.letterAppearance = appearance
        XCTAssertEqual(draft.state,.dirty)
        XCTAssertTrue(draft.flush())
        let restored = DraftSession(store:store)
        XCTAssertEqual(restored.buffer.letterAppearance,appearance)
        XCTAssertEqual(restored.buffer.text,text)
        XCTAssertEqual(restored.buffer.selection,selection)
    }
    @MainActor func testRapidSwitchesKeepIndependentAppearanceAndTextAcrossRestart() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let repository = LibraryRepository(directory:dir)
        let library = LibrarySession(repository:repository,debounceDelay:.seconds(60))
        let first = try XCTUnwrap(library.activeDocumentID)
        let firstAppearance = LetterAppearance(paperStyle:.cream,inkColor:.black,frameStyle:.roses)
        library.draft.buffer.text = "Первое 👩🏽‍💻"
        library.draft.buffer.letterAppearance = firstAppearance
        XCTAssertTrue(library.createDocument())
        let second = try XCTUnwrap(library.activeDocumentID)
        XCTAssertNil(library.draft.buffer.letterAppearance)
        let secondAppearance = LetterAppearance(paperStyle:.burgundy,inkColor:.gold,frameStyle:.thorns)
        library.draft.buffer.text = "Second letter"
        library.draft.buffer.letterAppearance = secondAppearance
        for _ in 0..<8 {
            XCTAssertTrue(library.openDocument(first))
            XCTAssertEqual(library.draft.buffer.letterAppearance,firstAppearance)
            XCTAssertEqual(library.draft.buffer.text,"Первое 👩🏽‍💻")
            XCTAssertTrue(library.openDocument(second))
            XCTAssertEqual(library.draft.buffer.letterAppearance,secondAppearance)
            XCTAssertEqual(library.draft.buffer.text,"Second letter")
        }
        XCTAssertTrue(library.draft.flush())
        let restored = LibrarySession(repository:repository)
        XCTAssertEqual(restored.draft.buffer.letterAppearance,secondAppearance)
        XCTAssertTrue(restored.openDocument(first))
        XCTAssertEqual(restored.draft.buffer.letterAppearance,firstAppearance)
        restored.draft.buffer.letterAppearance = nil
        XCTAssertTrue(restored.draft.flush())
        XCTAssertNil(try repository.load().activeDocument?.draft.letterAppearance)
    }
    @MainActor func testAppearanceUsesDebouncedAutosaveWithoutTextEdit() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let draft = DraftSession(store:AtomicDraftStore(directory:dir),debounceDelay:.milliseconds(10))
        draft.buffer.letterAppearance = LetterAppearance(paperStyle:.burgundy,frameStyle:.roses)
        try await Task.sleep(for:.milliseconds(250))
        guard case .saved = draft.state else { return XCTFail("Appearance was not autosaved") }
        XCTAssertEqual(try AtomicDraftStore(directory:dir).load()?.letterAppearance,draft.buffer.letterAppearance)
    }
    @MainActor func testSaveFailureDoesNotClaimSuccessOrDiscardAppearance() throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at:dir) }
        let store = AtomicDraftStore(directory:dir,write:{ _,_ in throw CocoaError(.fileWriteNoPermission) })
        let draft = DraftSession(store:store)
        let appearance = LetterAppearance(paperStyle:.cream,frameStyle:.victorian)
        draft.buffer.letterAppearance = appearance
        XCTAssertFalse(draft.flush())
        guard case .failed = draft.state else { return XCTFail("Save failure was hidden") }
        XCTAssertEqual(draft.buffer.letterAppearance,appearance)
    }
    @MainActor func testRenderedFramesLeaveCentralWritingPixelsUntouched() async throws {
        _ = NSApplication.shared
        let size = CGSize(width:680,height:620)
        func snapshot(_ style: FrameStyle) async throws -> NSBitmapImageRep {
            let host = NSHostingView(rootView: ZStack {
                LetterPaperSurface(appearance:LetterAppearance(paperStyle:.cream))
                LetterFrameView(style:style,dark:false)
            }.frame(width:size.width,height:size.height))
            let window = NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.borderless],backing:.buffered,defer:false)
            window.contentView = host
            defer { window.contentView = nil }
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for:.milliseconds(30))
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in:host.bounds))
            host.cacheDisplay(in:host.bounds,to:bitmap)
            return bitmap
        }
        let reference = try await snapshot(.none)
        let scale = Double(reference.pixelsWide)/size.width
        for style in [FrameStyle.thorns,.roses,.victorian] {
            let rendered = try await snapshot(style)
            for x in stride(from:46,through:634,by:21) {
                for y in stride(from:140,through:480,by:17) {
                    let px = Int(Double(x)*scale), py = Int(Double(y)*scale)
                    XCTAssertEqual(rendered.colorAt(x:px,y:py),reference.colorAt(x:px,y:py),"\(style) at \(x),\(y)")
                }
            }
        }
    }
    func testFrameEdgeStripsDoNotIntersectWritingArea() {
        for size in [CGSize(width:1280,height:900),CGSize(width:680,height:620),CGSize(width:620,height:540)] {
            let layout = EditorLayout(size:size)
            let x = max(60,layout.carriageX-10)
            let writing = CGRect(x:x,y:layout.inputY,width:size.width-x-45,height:layout.editorHeight)
            for strip in LetterFrameGeometry(size:size).strips { XCTAssertFalse(strip.intersects(writing)) }
        }
        XCTAssertEqual(FrameStyle.allCases.count,4)
        XCTAssertTrue(LetterAppearanceControls.matches("викторианский"))
    }
}
