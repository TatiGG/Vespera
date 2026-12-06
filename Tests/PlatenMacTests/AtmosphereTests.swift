import XCTest
import SwiftUI
import AppKit
@testable import PlatenMac

final class AtmosphereTests: XCTestCase {
    func testSettingsPersistWithoutRewritingThemeLightSoundOrDecorations() {
        let preferences = MemoryAppearancePreferences()
        let store = ThemeStore(defaults:preferences)
        store.theme = .classic
        store.setDecoration(.roses,enabled:true)
        let theme = preferences.data(forKey:ThemeStore.storageKey)
        let decorations = preferences.data(forKey:ThemeStore.decorationStorageKey)
        let sound = Data("sound preferences".utf8)
        preferences.set(sound,forKey:"PlatenMac.sound.test")
        store.atmosphere.rosesAnimated = false
        store.atmosphere.movement = .normal
        let restored = ThemeStore(defaults:preferences)
        XCTAssertEqual(restored.atmosphere,AtmosphereSettings(rosesAnimated:false,movement:.normal))
        XCTAssertEqual(restored.theme,.classic)
        XCTAssertEqual(preferences.data(forKey:ThemeStore.storageKey),theme)
        XCTAssertEqual(preferences.data(forKey:ThemeStore.decorationStorageKey),decorations)
        XCTAssertEqual(preferences.data(forKey:"PlatenMac.sound.test"),sound)
        restored.theme = .gothicRomance
        XCTAssertEqual(restored.atmosphere.movement,.normal)
    }
    func testMissingCorruptAndPartialSettingsKeepSafeDefaults() throws {
        let preferences = MemoryAppearancePreferences()
        XCTAssertEqual(ThemeStore(defaults:preferences).atmosphere.movement,.minimal)
        preferences.set(Data("bad json".utf8),forKey:AtmosphereSettings.storageKey)
        XCTAssertEqual(ThemeStore(defaults:preferences).atmosphere,AtmosphereSettings())
        let partial = try JSONDecoder().decode(AtmosphereSettings.self,from:Data(#"{"rosesAnimated":false,"movement":"future"}"#.utf8))
        XCTAssertFalse(partial.rosesAnimated)
        XCTAssertEqual(partial.movement,.minimal)
    }
    func testMotionRequiresAllGuardsAndRoseSelection() {
        for enabled in [false,true] {
            for movement in DecorationMovement.allCases {
                for reduced in [false,true] {
                    for active in [false,true] {
                        for decorations in [[Decoration](),[.heart],[.roses]] {
                            let settings = AtmosphereSettings(rosesAnimated:enabled,movement:movement)
                            XCTAssertEqual(settings.runs(reduceMotion:reduced,windowActive:active,decorations:decorations),enabled && movement != .off && !reduced && active && decorations == [.roses])
                        }
                    }
                }
            }
        }
    }
    func testMotionIsSlowBoundedAndOffIsExactlyStill() {
        var last: DecorationMotionFrame?
        for tick in 0..<1200 {
            let time = Double(tick)/24
            let frame = DecorationMotionFrame.sample(time:time,right:false,movement:.normal)
            XCTAssertLessThanOrEqual(abs(frame.branchDegrees),0.95)
            XCTAssertLessThanOrEqual(abs(frame.roseOffset.width),0.43)
            if let last { XCTAssertLessThan(abs(frame.branchDegrees-last.branchDegrees),0.01) }
            last = frame
            XCTAssertEqual(DecorationMotionFrame.sample(time:time,right:true,movement:.off),DecorationMotionFrame())
        }
        XCTAssertEqual(DecorationMotionFrame.sample(time:.infinity,right:false,movement:.normal),DecorationMotionFrame())
        XCTAssertLessThan(abs(DecorationMotionFrame.sample(time:5,right:false,movement:.minimal).branchDegrees),0.46)
    }
    func testPetalsAreRareBoundedAndNeverAccumulate() {
        for movement in [DecorationMovement.minimal,.normal] {
            var activeTicks = 0
            for tick in 0..<3000 {
                let time = Double(tick)/2
                var visible = 0
                for right in [false,true] {
                    if let petal = DecorationMotionFrame.sample(time:time,right:right,movement:movement).petal {
                        visible += 1
                        XCTAssertTrue((0...1).contains(petal.progress))
                        XCTAssertTrue((0...0.65).contains(petal.opacity))
                        XCTAssertLessThanOrEqual(abs(petal.drift),5)
                    }
                }
                XCTAssertLessThanOrEqual(visible,1)
                activeTicks += visible
            }
            XCTAssertLessThan(Double(activeTicks)/3000,0.18)
            XCTAssertNil(DecorationMotionFrame.sample(time:10,right:false,movement:movement).petal)
        }
    }
    func testFallingPetalsRemainInEdgeStripsAboveRail() {
        for size in [CGSize(width:1280,height:900),CGSize(width:680,height:620),CGSize(width:620,height:540)] {
            for placement in DecorationEdgeLayout.placements(size:size,enabled:[.roses]) {
                let right = placement.kind == .branchRight
                for time in stride(from:0.0,to:300,by:0.25) {
                    guard let petal = DecorationMotionFrame.sample(time:time,right:right,movement:.normal).petal else { continue }
                    let point = DecorationMotionFrame.petalCenter(frame:placement.frame,right:right,petal:petal,railY:EditorLayout(size:size).railY)
                    XCTAssertTrue(point.x+5 < 45 || point.x-5 > size.width-45)
                    XCTAssertGreaterThan(point.y-5,104)
                    XCTAssertLessThan(point.y+5,EditorLayout(size:size).railY-65)
                }
            }
        }
    }
    func testSearchFindsOnlyImplementedAtmosphereControls() {
        for query in ["Атмосфера","анимация","лепестки","движение"] { XCTAssertTrue(AtmosphereControls.matches(query)) }
        XCTAssertTrue(AtmosphereControls.matches("Focus Mode"))
        XCTAssertTrue(AtmosphereControls.matches("фоновый звук"))
    }
    @MainActor private func snapshot(time: Double, reduceMotion: Bool = false, enabled: Bool = true) async throws -> NSBitmapImageRep {
        _ = NSApplication.shared
        let view = ZStack {
            PaperSurface()
            EdgeOrnaments(enabled:[.roses],atmosphere:AtmosphereSettings(rosesAnimated:enabled,movement:.normal),previewTime:time)
        }.environment(\.platenTheme,.gothicRomance).environment(\.decorationReduceMotionForProof,reduceMotion).frame(width:680,height:620)
        let host = NSHostingView(rootView:view)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:680,height:620),styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(30))
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in:host.bounds))
        host.cacheDisplay(in:host.bounds,to:image)
        return image
    }
    @MainActor func testMovingDecorAndPetalsNeverChangeCentralPixels() async throws {
        let reference = try await snapshot(time:0,enabled:false)
        for time in [10.0,46.5,89.5] {
            let image = try await snapshot(time:time)
            let scale = Double(image.pixelsWide)/680
            for x in stride(from:46,through:634,by:21) {
                for y in stride(from:110,through:535,by:17) {
                    let px = Int(Double(x)*scale),py = Int(Double(y)*scale)
                    XCTAssertEqual(image.colorAt(x:px,y:py),reference.colorAt(x:px,y:py))
                }
            }
        }
    }
    @MainActor func testMotionActuallyChangesEdgePixels() async throws {
        let still = try await snapshot(time:0,enabled:false)
        let moving = try await snapshot(time:46.5)
        let scale = Double(moving.pixelsWide)/680
        var differences = 0
        for x in stride(from:3,through:43,by:2) {
            for y in stride(from:110,through:420,by:3) {
                let px = Int(Double(x)*scale), py = Int(Double(y)*scale)
                if still.colorAt(x:px,y:py) != moving.colorAt(x:px,y:py) { differences += 1 }
            }
        }
        XCTAssertGreaterThan(differences,5)
    }
    @MainActor func testAtmosphereChangesPreserveKeyboardFocusTextAndUndo() async throws {
        _ = NSApplication.shared
        let store = ThemeStore(defaults:MemoryAppearancePreferences())
        let buffer = EditorBuffer()
        let host = NSHostingView(rootView:EditorView(appearance:store,buffer:buffer).frame(width:680,height:620))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:680,height:620),styleMask:[.titled],backing:.buffered,defer:false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for:.milliseconds(150))
        let text = try XCTUnwrap(window.firstResponder as? WritingTextView)
        text.insertText("Привет Hello 👩🏽‍💻",replacementRange:NSRange(location:NSNotFound,length:0))
        text.breakUndoCoalescing()
        let selection = text.selectedRange()
        for mode in DecorationMovement.allCases { store.atmosphere.movement = mode }
        store.atmosphere.rosesAnimated = false
        try await Task.sleep(for:.milliseconds(60))
        XCTAssertTrue(window.firstResponder === text)
        XCTAssertEqual(text.selectedRange(),selection)
        XCTAssertEqual(buffer.text,"Привет Hello 👩🏽‍💻")
        text.undo(nil)
        XCTAssertTrue(buffer.text.isEmpty)
        text.redo(nil)
        XCTAssertEqual(buffer.text,"Привет Hello 👩🏽‍💻")
    }
    @MainActor func testReduceMotionAndOffRenderIdenticalStaticDecorAtEveryTime() async throws {
        let reference = try await snapshot(time:0,enabled:false)
        let reduced = try await snapshot(time:46.5,reduceMotion:true)
        let off = try await snapshot(time:89.5,enabled:false)
        for x in stride(from:2,to:reference.pixelsWide,by:8) {
            for y in stride(from:104,to:reference.pixelsHigh-30,by:9) {
                XCTAssertEqual(reference.colorAt(x:x,y:y),reduced.colorAt(x:x,y:y))
                XCTAssertEqual(reference.colorAt(x:x,y:y),off.colorAt(x:x,y:y))
            }
        }
    }
    func testLongRunningMotionModelDoesNotBuildStateOrSlowDown() {
        let start = Date()
        var petals = 0
        for index in 0..<100_000 {
            if DecorationMotionFrame.sample(time:Double(index)/4,right:index.isMultiple(of:2),movement:.normal).petal != nil { petals += 1 }
        }
        XCTAssertGreaterThan(petals,0)
        XCTAssertLessThan(Date().timeIntervalSince(start),3)
    }
}
