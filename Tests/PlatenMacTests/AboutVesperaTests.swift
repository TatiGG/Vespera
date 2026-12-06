import XCTest
import SwiftUI
import AppKit
@testable import PlatenMac

final class AboutVesperaTests: XCTestCase {
    func testReleaseVersionComesFromMetadataAndBundleIdentifierIsPreserved() {
        let configured = AppReleaseInfo(info:[:])
        XCTAssertEqual(configured.version,"1.0")
        XCTAssertEqual(configured.build,"9")
        XCTAssertEqual(AppReleaseInfo.bundled["CFBundleIdentifier"] as? String,"local.platenmac.preview")
        let realBundle = AppReleaseInfo(info:["CFBundleShortVersionString":"2.3","CFBundleVersion":"99"])
        XCTAssertEqual(realBundle.version,"2.3"); XCTAssertEqual(realBundle.build,"99")
        XCTAssertEqual(AppReleaseInfo.support,"pr.tamedvedeva@gmail.com")
    }
    func testAcknowledgementsPreserveAttributionAndEnglishUIHasTranslations() {
        for language in AppLanguage.allCases {
            let credits = AppAcknowledgements.text(language:language)
            for name in ["Konrad Gutkowski","_stubb","CC BY 4.0","CC0 1.0","creativecommons.org"] { XCTAssertTrue(credits.contains(name)) }
        }
        for key in ["Там, где тишина становится словами","Лицензии и благодарности","Конфиденциальность","Поддержка","Бесплатно · Без подписок, покупок и рекламы"] {
            XCTAssertNotEqual(Localizer.text(key,language:.en),key)
        }
    }
    @MainActor func testAboutRendersBothLanguagesAndExpandedCreditsWithoutChangingPreferences() async throws {
        _ = NSApplication.shared
        for language in AppLanguage.allCases {
            let prefs = MemoryAppearancePreferences()
            let store = LanguageStore(preferences:prefs); store.language = language
            let baseline = prefs.data(forKey:LanguageStore.storageKey)
            let host = NSHostingView(rootView:AboutVesperaView(licensesInitiallyExpanded:true).vesperaLocalized(store:store).frame(width:560,height:640))
            host.frame = CGRect(x:0,y:0,width:560,height:640)
            let window = NSWindow(contentRect:host.frame,styleMask:[.borderless],backing:.buffered,defer:false)
            window.contentView = host; defer { window.contentView = nil }
            host.layoutSubtreeIfNeeded(); try await Task.sleep(for:.milliseconds(60))
            XCTAssertNotNil(host.bitmapImageRepForCachingDisplay(in:host.bounds))
            XCTAssertEqual(prefs.data(forKey:LanguageStore.storageKey),baseline)
        }
    }
}

final class PackagedResourceTests: XCTestCase {
    func testRelocatedAppResolvesItsOwnBundleWithoutDeveloperBuildPath() throws {
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent("vespera-resource-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at:fixture) }
        let app = fixture.appendingPathComponent("Relocated.app")
        let bundle = app.appendingPathComponent("Contents/Resources/"+AppResources.name)
        let contents = bundle.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at:contents.appendingPathComponent("Resources"),withIntermediateDirectories:true)
        let info: [String:Any] = ["CFBundleIdentifier":"local.vespera.resource-test","CFBundleName":"Test resources","CFBundlePackageType":"BNDL","CFBundleInfoDictionaryVersion":"6.0"]
        try PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0).write(to:contents.appendingPathComponent("Info.plist"))
        try Data("fixture only".utf8).write(to:contents.appendingPathComponent("Resources/probe.txt"))
        let resolved = try XCTUnwrap(AppResources.packagedBundle(in:app))
        let probe = try XCTUnwrap(resolved.url(forResource:"probe",withExtension:"txt"))
        XCTAssertEqual(try String(contentsOf:probe),"fixture only")
        XCTAssertNil(AppResources.packagedBundle(in:fixture.appendingPathComponent("Missing.app")))
    }
}
