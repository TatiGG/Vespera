import XCTest
@testable import PlatenMac

final class ThemeTests: XCTestCase {
    func testDefaultAndRelaunchPersistence() {
        let defaults = MemoryAppearancePreferences()
        let first = ThemeStore(defaults: defaults)
        XCTAssertEqual(first.theme, .gothicRomance)
        XCTAssertEqual(first.lighting.color, .red)
        first.lighting = Lighting(color: .burgundy, brightness: 0.6, width: 1.3, followsCarriage: false)
        first.theme = .classic
        XCTAssertEqual(first.lighting.color, .warm)
        let relaunched = ThemeStore(defaults: defaults)
        XCTAssertEqual(relaunched.theme, .classic)
        relaunched.theme = .gothicRomance
        XCTAssertEqual(relaunched.lighting, Lighting(color: .burgundy, brightness: 0.6, width: 1.3, followsCarriage: false))
    }
    func testCorruptStorageAndBounds() {
        let defaults = MemoryAppearancePreferences()
        defaults.set(Data("invalid".utf8), forKey: ThemeStore.storageKey)
        let store = ThemeStore(defaults: defaults)
        XCTAssertEqual(store.theme, .gothicRomance)
        store.lighting = Lighting(color: .red, brightness: 4, width: -1)
        XCTAssertEqual(store.lighting.brightness, 1)
        XCTAssertEqual(store.lighting.width, 0.55)
    }
    func testLayoutKeepsWritingAboveRailAndInsideOrnaments() {
        for size in [CGSize(width: 1280, height: 900), CGSize(width: 680, height: 620)] {
            let layout = EditorLayout(size: size)
            XCTAssertLessThan(layout.inputY + layout.editorHeight, layout.railY - 60)
            XCTAssertGreaterThan(max(60, layout.carriageX - 10), 45)
            XCTAssertLessThan(layout.panelWidth, size.width)
        }
        XCTAssertTrue(Theme.classic.decorations.isEmpty)
        XCTAssertEqual(Theme.gothicRomance.decorations, [.roses])
        XCTAssertEqual(Decoration.allCases.filter(\.implemented), [.roses, .heart])
    }
}
