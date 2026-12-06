import XCTest
import SwiftUI
import AppKit
@testable import PlatenMac

final class DecorationTests: XCTestCase {
    func testLegacyDecorationsMigrateToCombinedRoseAndRemoveMoonAndKey() throws {
        let preferences = MemoryAppearancePreferences()
        var saved = DecorationPreferences()
        saved.gothic.items = ["thorns", "roses", "moon", "key", "heart", "future-flower"]
        preferences.set(try JSONEncoder().encode(saved), forKey: ThemeStore.decorationStorageKey)
        let store = ThemeStore(defaults: preferences)
        XCTAssertEqual(store.decorationSelection.items, ["roses", "heart", "future-flower"])
        XCTAssertEqual(store.enabledDecorations, [.roses, .heart])
        store.setDecoration(.roses, enabled: false)
        XCTAssertEqual(ThemeStore(defaults: preferences).enabledDecorations, [.heart])
        XCTAssertFalse(DecorationControls.matches("луна"))
        XCTAssertFalse(DecorationControls.matches("ключ"))
        XCTAssertTrue(DecorationEdgeLayout.placements(size: CGSize(width: 680, height: 620), enabled: [.moon, .key]).isEmpty)
    }
    func testApprovedDefaultAppearanceIsPreserved() {
        let store = ThemeStore(defaults: MemoryAppearancePreferences())
        XCTAssertEqual(store.theme, .gothicRomance)
        XCTAssertEqual(store.enabledDecorations, [.roses])
        store.theme = .classic
        XCTAssertTrue(store.enabledDecorations.isEmpty)
        XCTAssertEqual(Decoration.available, [.roses, .heart])
        XCTAssertFalse(Decoration.raven.implemented)
    }
    func testIndividualChoicesPersistIndependentlyForEachTheme() {
        let preferences = MemoryAppearancePreferences()
        let store = ThemeStore(defaults: preferences)
        store.setDecoration(.heart, enabled: true)
        store.setDecoration(.heart, enabled: true)
        store.setDecoration(.roses, enabled: false)
        store.theme = .classic
        store.setDecoration(.heart, enabled: true)
        let restored = ThemeStore(defaults: preferences)
        XCTAssertEqual(restored.theme, .classic)
        XCTAssertEqual(restored.enabledDecorations, [.heart])
        restored.theme = .gothicRomance
        XCTAssertEqual(restored.enabledDecorations, [.heart])
    }
    func testMasterSwitchKeepsSelectedItemsAcrossReload() {
        let preferences = MemoryAppearancePreferences()
        let store = ThemeStore(defaults: preferences)
        store.setDecoration(.heart, enabled: true)
        let items = store.decorationSelection.items
        var selection = store.decorationSelection
        selection.enabled = false
        store.decorationSelection = selection
        let restored = ThemeStore(defaults: preferences)
        XCTAssertTrue(restored.enabledDecorations.isEmpty)
        XCTAssertEqual(restored.decorationSelection.items, items)
        var enabled = restored.decorationSelection; enabled.enabled = true; restored.decorationSelection = enabled
        XCTAssertEqual(restored.enabledDecorations, [.roses, .heart])
    }
    func testNewSettingsDoNotRewriteLightingSoundOrOldAppearancePayload() {
        let preferences = MemoryAppearancePreferences()
        let store = ThemeStore(defaults: preferences)
        store.lighting = Lighting(color: .burgundy, brightness: 0.42, width: 1.3, followsCarriage: false)
        let appearance = preferences.data(forKey: ThemeStore.storageKey)
        let sound = Data("untouched sound preferences".utf8)
        preferences.set(sound, forKey: TypewriterSoundController.storageKey)
        store.setDecoration(.heart, enabled: true)
        XCTAssertEqual(preferences.data(forKey: ThemeStore.storageKey), appearance)
        XCTAssertEqual(preferences.data(forKey: TypewriterSoundController.storageKey), sound)
        XCTAssertEqual(ThemeStore(defaults: preferences).lighting, store.lighting)
    }
    func testCorruptDecorationSettingsDoNotResetExistingAppearance() {
        let preferences = MemoryAppearancePreferences()
        let original = ThemeStore(defaults: preferences)
        original.theme = .classic
        original.lighting = Lighting(color: .red, brightness: 0.6, width: 0.7, followsCarriage: false)
        preferences.set(Data("bad JSON".utf8), forKey: ThemeStore.decorationStorageKey)
        let restored = ThemeStore(defaults: preferences)
        XCTAssertEqual(restored.theme, .classic)
        XCTAssertEqual(restored.lighting, original.lighting)
        XCTAssertTrue(restored.enabledDecorations.isEmpty)
        restored.theme = .gothicRomance
        XCTAssertEqual(restored.enabledDecorations, [.roses])
    }
    func testUnknownIdentifiersSurviveEditsButUnsupportedResourcesAreNotRendered() throws {
        let preferences = MemoryAppearancePreferences()
        var saved = DecorationPreferences()
        saved.gothic.items = ["roses", "roses", "future-flower", "raven"]
        preferences.set(try JSONEncoder().encode(saved), forKey: ThemeStore.decorationStorageKey)
        let store = ThemeStore(defaults: preferences)
        XCTAssertEqual(store.enabledDecorations, [.roses])
        store.setDecoration(.heart, enabled: true)
        XCTAssertTrue(store.decorationSelection.items.contains("future-flower"))
        XCTAssertEqual(store.decorationSelection.items.filter { $0 == "roses" }.count, 1)
        store.setDecoration(.raven, enabled: true)
        XCTAssertEqual(store.enabledDecorations, [.roses, .heart])
    }
    func testAllDecorationsStayOutsideWritingAreaToolbarAndMechanism() {
        for size in [CGSize(width: 1280, height: 900), CGSize(width: 680, height: 620), CGSize(width: 620, height: 540)] {
            let layout = EditorLayout(size: size)
            let writing = CGRect(x: max(60, layout.carriageX - 10), y: layout.inputY, width: size.width - max(60, layout.carriageX - 10) - 45, height: layout.editorHeight)
            let placements = DecorationEdgeLayout.placements(size: size, enabled: Decoration.available)
            XCTAssertEqual(placements.count, 3)
            for placement in placements {
                XCTAssertFalse(placement.frame.intersects(writing))
                XCTAssertTrue(placement.frame.maxX <= 45 || placement.frame.minX >= size.width - 45)
                XCTAssertGreaterThan(placement.frame.minY, 104)
                XCTAssertLessThan(placement.frame.maxY, layout.railY - 60)
                XCTAssertTrue(CGRect(origin: .zero, size: size).contains(placement.frame))
            }
            for (index, first) in placements.enumerated() {
                for second in placements.dropFirst(index + 1) { XCTAssertFalse(first.frame.intersects(second.frame)) }
            }
        }
    }
    func testEveryIndividualResourceCanBeEnabledWithoutEnablingOthers() {
        let size = CGSize(width: 680, height: 620)
        for decoration in Decoration.available {
            let store = ThemeStore(defaults: MemoryAppearancePreferences())
            store.decorationSelection = DecorationSelection(items: [])
            store.setDecoration(decoration, enabled: true)
            XCTAssertEqual(store.enabledDecorations, [decoration])
            XCTAssertFalse(DecorationEdgeLayout.placements(size: size, enabled: store.enabledDecorations).isEmpty)
            store.setDecoration(decoration, enabled: false)
            XCTAssertTrue(DecorationEdgeLayout.placements(size: size, enabled: store.enabledDecorations).isEmpty)
        }
        XCTAssertTrue(DecorationEdgeLayout.placements(size: size, enabled: [.raven]).isEmpty)
    }
    func testNewVectorPathsAreNonemptyAndFitTheirNormalizedBounds() {
        for kind in [DecorationPlacement.Kind.heart] {
            let path = DecorationArtwork.path(for: kind)
            XCTAssertFalse(path.isEmpty)
            let bounds = path.cgPath.boundingBoxOfPath
            XCTAssertGreaterThanOrEqual(bounds.minX, 0)
            XCTAssertGreaterThanOrEqual(bounds.minY, 0)
            XCTAssertLessThanOrEqual(bounds.maxX, 1)
            XCTAssertLessThanOrEqual(bounds.maxY, 1)
        }
    }
    func testStudioSearchFindsAllAvailableDecorations() {
        for query in ["украшения", "роза", "шипы", "сердце"] { XCTAssertTrue(DecorationControls.matches(query)) }
        XCTAssertFalse(DecorationControls.matches("несуществующая настройка"))
    }
    @MainActor private func snapshot(_ enabled: [Decoration]) async throws -> NSBitmapImageRep {
        _ = NSApplication.shared
        let size = CGSize(width: 680, height: 620)
        let host = NSHostingView(rootView: ZStack { PaperSurface(); EdgeOrnaments(enabled: enabled) }.environment(\.platenTheme, .gothicRomance).frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(30))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return bitmap
    }
    @MainActor func testRenderedOrnamentsDoNotChangeCentralPaperPixels() async throws {
        let off = try await snapshot([])
        let on = try await snapshot(Decoration.available)
        let scale = Double(on.pixelsWide) / 680
        for x in stride(from: 60, through: 630, by: 30) {
            for y in stride(from: 120, through: 500, by: 20) {
                let a = try XCTUnwrap(off.colorAt(x: Int(Double(x) * scale), y: Int(Double(y) * scale))).usingColorSpace(.sRGB)!
                let b = try XCTUnwrap(on.colorAt(x: Int(Double(x) * scale), y: Int(Double(y) * scale))).usingColorSpace(.sRGB)!
                XCTAssertEqual(a.redComponent, b.redComponent, accuracy: 0.001)
                XCTAssertEqual(a.greenComponent, b.greenComponent, accuracy: 0.001)
                XCTAssertEqual(a.blueComponent, b.blueComponent, accuracy: 0.001)
            }
        }
    }
    @MainActor func testSettingsUpdateRenderedEditorAndDoNotBreakNativeInput() async throws {
        _ = NSApplication.shared
        let store = ThemeStore(defaults: MemoryAppearancePreferences())
        let buffer = EditorBuffer()
        let host = NSHostingView(rootView: EditorView(previewLight: true, appearance: store, buffer: buffer).frame(width: 680, height: 620))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        let text = try XCTUnwrap(window.firstResponder as? WritingTextView)
        for decoration in Decoration.available { store.setDecoration(decoration, enabled: true) }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(window.firstResponder === text)
        text.insertText("Письмо 🌹", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(buffer.text, "Письмо 🌹")
        var selection = store.decorationSelection; selection.enabled = false; store.decorationSelection = selection
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(window.firstResponder === text)
        text.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(buffer.text, "Письмо 🌹!")
    }
    @MainActor func testDecorationSearchAndSettingChangesKeepStudioKeyboardFocus() async throws {
        _ = NSApplication.shared
        let store = ThemeStore(defaults: MemoryAppearancePreferences())
        let buffer = EditorBuffer()
        let host = NSHostingView(rootView: EditorView(previewStudio: true, previewLight: true, appearance: store, buffer: buffer, studioSearch: "украшения").frame(width: 680, height: 620))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 620), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        let search = try XCTUnwrap(window.firstResponder as? NSTextView)
        XCTAssertFalse(search is WritingTextView)
        XCTAssertEqual(search.string, "украшения")
        store.setDecoration(.heart, enabled: true)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(window.firstResponder === search)
        XCTAssertEqual(search.string, "украшения")
        XCTAssertTrue(buffer.text.isEmpty)
    }

}
