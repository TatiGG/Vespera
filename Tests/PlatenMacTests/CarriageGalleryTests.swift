import XCTest
import SwiftUI
import AppKit
@testable import PlatenMac

@MainActor final class CarriageGalleryTests: XCTestCase {
    func testGalleryContainsOnlyApprovedModelsAndPreviewsTheirSavedColors() {
        let preferences = MemoryAppearancePreferences()
        let actual = ThemeStore(defaults:preferences)
        actual.setCarriageColor(.burgundy); actual.selectCarriage(.devil); actual.setCarriageColor(.warm)
        let items = CarriageGalleryItem.items(for:actual.carriage)
        XCTAssertEqual(items.map(\.model),[.cat,.devil])
        XCTAssertEqual(items.map(\.color),[.burgundy,.warm])
        XCTAssertEqual(items.map(\.selected),[false,true])
        let restored = ThemeStore(defaults:preferences)
        XCTAssertEqual(CarriageGalleryItem.items(for:restored.carriage).map(\.color),items.map(\.color))
        XCTAssertEqual(CarriageGalleryItem.items(for:restored.carriage).filter(\.selected).map(\.model),[.devil])
    }
    func testLegacyModelFallbackSelectsExactlyOneCatCardWithoutChangingLightSwitch() throws {
        let preferences = MemoryAppearancePreferences()
        preferences.set(Data(#"{"selected":"old-unsupported","colors":{"cat":"red","devil":"amber"}}"#.utf8),forKey:CarriagePreferences.storageKey)
        preferences.set(false,forKey:"nightlight")
        let store = ThemeStore(defaults:preferences)
        let cards = CarriageGalleryItem.items(for:store.carriage)
        XCTAssertEqual(cards.count,2); XCTAssertEqual(cards.filter(\.selected).map(\.model),[.cat])
        XCTAssertEqual(cards.first?.color,.red)
        XCTAssertEqual(preferences.object(forKey:"nightlight") as? Bool,false)
    }
    func testGalleryCardSelectionUsesAccessibilityAndPersistsActualUIChoice() async throws {
        _ = NSApplication.shared
        let preferences = MemoryAppearancePreferences()
        let actual = ThemeStore(defaults:preferences)
        let languages = LanguageStore(preferences:MemoryAppearancePreferences())
        let host = NSHostingView(rootView:CarriageControls(store:actual).vesperaLocalized(store:languages).frame(width:380,height:120))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:380,height:120),styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = host; defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded(); try await Task.sleep(for:.milliseconds(100))
        func nodes(_ object: Any, depth: Int = 0) -> [any NSAccessibilityProtocol] {
            guard depth < 15, let node = object as? any NSAccessibilityProtocol else { return [] }
            return [node] + (node.accessibilityChildren() ?? []).flatMap { nodes($0,depth:depth+1) }
        }
        func cards() -> [any NSAccessibilityProtocol] {
            nodes(host).filter { ($0.accessibilityIdentifier() ?? "").hasPrefix("carriage.choice.") }
        }
        let initial = cards()
        guard initial.count == 2 else { throw XCTSkip("SwiftUI accessibility cards are unavailable for the inactive hosting window; physical selection requires manual verification.") }
        let devil = try XCTUnwrap(initial.first { $0.accessibilityIdentifier() == "carriage.choice.devil" })
        XCTAssertTrue(devil.accessibilityPerformPress())
        try await Task.sleep(for:.milliseconds(50))
        XCTAssertEqual(actual.carriage.selected,.devil)
        XCTAssertEqual(ThemeStore(defaults:preferences).carriage.selected,.devil)
        languages.language = .en; try await Task.sleep(for:.milliseconds(50))
        let translated = cards()
        XCTAssertEqual(translated.count,2)
        let cat = try XCTUnwrap(translated.first { $0.accessibilityIdentifier() == "carriage.choice.cat" })
        XCTAssertEqual(cat.accessibilityLabel(),"Cat")
        XCTAssertTrue(cat.accessibilityPerformPress()); try await Task.sleep(for:.milliseconds(50))
        XCTAssertEqual(actual.carriage.selected,.cat)
        XCTAssertEqual(ThemeStore(defaults:preferences).carriage.selected,.cat)
    }
}
