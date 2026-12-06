import XCTest
import SwiftUI
import AppKit
@testable import PlatenMac

@MainActor final class CarriageModelTests: XCTestCase {
    func testExactlyTwoModelsAndTheirDefaultColors() {
        XCTAssertEqual(CarriageModel.allCases.map(\.title),["Кошечка","Дьяволица"])
        let store = ThemeStore(defaults:MemoryAppearancePreferences())
        XCTAssertEqual(store.carriage.selected,.cat); XCTAssertEqual(store.editorLighting.color,.amber)
        XCTAssertEqual(store.editorLighting.color.rgb.0,231.0/255,accuracy:0.0001)
        XCTAssertEqual(store.editorLighting.color.rgb.1,172.0/255,accuracy:0.0001)
        store.selectCarriage(.devil)
        XCTAssertEqual(store.editorLighting.color,.deepRed)
        XCTAssertEqual(store.editorLighting.color.rgb.0,168.0/255,accuracy:0.0001)
        XCTAssertEqual(store.editorLighting.color.rgb.2,67.0/255,accuracy:0.0001)
    }
    func testManualColorsAreIndependentAndSurviveStoreRecreation() {
        let defaults = MemoryAppearancePreferences()
        let actual = ThemeStore(defaults:defaults)
        actual.setCarriageColor(.burgundy)
        actual.selectCarriage(.devil); actual.setCarriageColor(.warm)
        actual.selectCarriage(.cat); XCTAssertEqual(actual.editorLighting.color,.burgundy)
        actual.selectCarriage(.devil); XCTAssertEqual(actual.editorLighting.color,.warm)
        let restored = ThemeStore(defaults:defaults)
        XCTAssertEqual(restored.carriage.selected,.devil); XCTAssertEqual(restored.editorLighting.color,.warm)
        restored.selectCarriage(.cat); XCTAssertEqual(restored.editorLighting.color,.burgundy)
    }
    func testModelSelectionCannotEnableDisabledNightlightOrChangeOtherSettings() throws {
        let defaults = MemoryAppearancePreferences()
        defaults.set(false,forKey:"nightlight")
        let store = ThemeStore(defaults:defaults)
        store.lighting = Lighting(color:.red,brightness:0.34,width:1.23,followsCarriage:false)
        let original = store.lighting
        for model in CarriageModel.allCases { store.selectCarriage(model); XCTAssertEqual(defaults.object(forKey:"nightlight") as? Bool,false); XCTAssertEqual(store.lighting,original) }
        XCTAssertEqual(ThemeStore(defaults:defaults).lighting,original)
    }
    func testUnknownStoredModelFallsBackToCatAndOldSettingsRemainReadable() throws {
        let defaults = MemoryAppearancePreferences()
        defaults.set(Data(#"{"selected":"unsupported-old-model","colors":{"devil":"warm","cat":"burgundy"}}"#.utf8),forKey:CarriagePreferences.storageKey)
        let store = ThemeStore(defaults:defaults)
        XCTAssertEqual(store.editorLighting.color,.burgundy)
        store.selectCarriage(.devil); XCTAssertEqual(store.editorLighting.color,.warm)
        let empty = try JSONDecoder().decode(CarriagePreferences.self,from:Data("{}".utf8))
        XCTAssertEqual(empty.selected,.cat); XCTAssertEqual(empty.color,.amber)
    }
    func testPointerHitAreaIncludesEarsHornsAndBodyButNotEmptyCorners() {
        let parent = NSView(frame:NSRect(x:0,y:0,width:400,height:250))
        for model in CarriageModel.allCases {
            let control = CarriageToggleControl(frame:NSRect(x:100,y:50,width:146,height:86))
            parent.addSubview(control); control.model = model
            let path = CarriageSilhouette(model:model).path(in:control.bounds)
            XCTAssertTrue(path.contains(CGPoint(x:73,y:57)))
            let feature = model == .cat ? CGPoint(x:23,y:17) : CGPoint(x:16,y:15)
            XCTAssertTrue(path.contains(feature),"Feature must be clickable for \(model)")
            XCTAssertTrue(control.hitTest(control.convert(feature,to:parent)) === control)
            XCTAssertTrue(control.hitTest(control.convert(CGPoint(x:73,y:57),to:parent)) === control)
            XCTAssertNil(control.hitTest(control.convert(CGPoint(x:1,y:1),to:parent)))
            control.isEnabled = false
            XCTAssertNil(control.hitTest(control.convert(feature,to:parent)))
            control.removeFromSuperview()
        }
    }
    func testNativeMouseHandlerTogglesBothModelsWithoutChangingTextCursorOrResponder() throws {
        _ = NSApplication.shared
        for model in CarriageModel.allCases {
            let buffer = EditorBuffer(text:"Привет Hello")
            buffer.selection = NSRange(location:4,length:2)
            let editor = WritingEditorController(buffer:buffer)
            let root = NSView(frame:NSRect(x:0,y:0,width:680,height:620))
            let window = NSWindow(contentRect:root.frame,styleMask:[.borderless],backing:.buffered,defer:false)
            window.contentView = root; defer { window.contentView = nil }
            root.addSubview(editor.scrollView)
            let control = CarriageToggleControl(frame:NSRect(x:200,y:250,width:146,height:86)); control.model = model; root.addSubview(control)
            var enabled = false, clicks = 0
            let defaults = MemoryAppearancePreferences()
            control.toggle = { enabled.toggle(); clicks += 1; defaults.set(enabled,forKey:"nightlight") }
            window.makeFirstResponder(editor.textView)
            let selection = buffer.selection
            let point = control.convert(NSPoint(x:73,y:57),to:nil)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with:.leftMouseDown,location:point,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1))
            let hitPoint = control.convert(NSPoint(x:73,y:57),to:root.superview)
            let target = try XCTUnwrap(root.hitTest(hitPoint) as? CarriageToggleControl)
            XCTAssertTrue(target === control)
            target.mouseDown(with:event)
            XCTAssertEqual(clicks,1); XCTAssertTrue(enabled)
            XCTAssertTrue(window.firstResponder === editor.textView)
            target.mouseDown(with:event)
            XCTAssertEqual(clicks,2); XCTAssertFalse(enabled)
            XCTAssertEqual(defaults.object(forKey:"nightlight") as? Bool,false)
            XCTAssertEqual(buffer.text,"Привет Hello"); XCTAssertEqual(buffer.selection,selection)
            XCTAssertEqual(editor.textView.string,"Привет Hello")
        }
    }
    func testSpaceEnterAndAccessibilityPressToggleWithoutTextInput() throws {
        _ = NSApplication.shared
        let control = CarriageToggleControl(frame:NSRect(x:0,y:0,width:146,height:86))
        let window = NSWindow(contentRect:control.frame,styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView = control; defer { window.contentView = nil }
        XCTAssertTrue(window.makeFirstResponder(control))
        var toggles = 0; control.toggle = { toggles += 1 }
        for code: UInt16 in [49,36] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,characters:code == 49 ? " " : "\r",charactersIgnoringModifiers:"",isARepeat:false,keyCode:code))
            window.sendEvent(event)
        }
        XCTAssertTrue(control.accessibilityPerformPress()); XCTAssertEqual(toggles,3)
        control.isEnabled = false; XCTAssertFalse(control.accessibilityPerformPress()); XCTAssertEqual(toggles,3)
    }
    func testLightFollowsMeasuredCaretOnlyWhenEnabledAndStaysWithinRailOnResize() {
        for size in [CGSize(width:680,height:620),CGSize(width:1280,height:900)] {
            let layout = EditorLayout(size:size)
            var lighting = Lighting(color:.amber,followsCarriage:true)
            let x = CarriageGeometry.position(caretX:10000,editorOriginX:100,windowWidth:size.width)
            XCTAssertLessThanOrEqual(x,size.width-96)
            XCTAssertEqual(WritingNightlightView.sourceX(lighting:lighting,carriageX:x,parkedX:layout.carriageX),x)
            lighting.followsCarriage = false
            XCTAssertEqual(WritingNightlightView.sourceX(lighting:lighting,carriageX:x,parkedX:layout.carriageX),layout.carriageX)
            XCTAssertEqual(WritingNightlightView.sourceX(lighting:lighting,carriageX:96,parkedX:layout.carriageX),layout.carriageX)
        }
    }
    func testBackupSettingsIncludeModelsAndTheirIndividualColors() throws {
        let preferences = MemoryAppearancePreferences()
        let actual = ThemeStore(defaults:preferences); actual.selectCarriage(.devil); actual.setCarriageColor(.burgundy)
        let snapshot = BackupSettings.capture(preferences); try snapshot.validate()
        actual.selectCarriage(.cat)
        snapshot.apply(to:preferences); actual.reloadPreferences()
        XCTAssertEqual(actual.carriage.selected,.devil); XCTAssertEqual(actual.editorLighting.color,.burgundy)
    }
    func testEditorHitTestingReachesBodyAndFeaturesWithLightOffAndBlocksBehindStudio() async throws {
        _ = NSApplication.shared
        for model in CarriageModel.allCases {
            for size in [CGSize(width:680,height:620),CGSize(width:1280,height:900)] {
                for studio in [false,true] {
                    let store = ThemeStore(defaults:MemoryAppearancePreferences()); store.selectCarriage(model)
                    let host = NSHostingView(rootView:EditorView(previewStudio:studio,previewLight:false,appearance:store,studioSearch:studio ? "Кошечка" : "").frame(width:size.width,height:size.height))
                    let window = NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.borderless],backing:.buffered,defer:false)
                    window.contentView = host; defer { window.contentView = nil }
                    host.layoutSubtreeIfNeeded(); try await Task.sleep(for:.milliseconds(80))
                    func controls(_ view: NSView) -> [CarriageToggleControl] {
                        (view as? CarriageToggleControl).map { [$0] } ?? view.subviews.flatMap(controls)
                    }
                    let control = try XCTUnwrap(controls(host).first)
                    XCTAssertEqual(control.model,model); XCTAssertEqual(control.isEnabled,!studio)
                    let center = control.convert(CGPoint(x:73,y:57),to:host)
                    XCTAssertEqual(center.y,EditorLayout(size:size).railY,accuracy:1)
                    for local in [CGPoint(x:73,y:57),model == .cat ? CGPoint(x:23,y:17) : CGPoint(x:16,y:15)] {
                        let hit = host.hitTest(control.convert(local,to:host.superview))
                        if studio { XCTAssertFalse(hit === control) }
                        else { XCTAssertTrue(hit === control,"Editor overlay blocked the carriage") }
                    }
                }
            }
        }
    }

}
