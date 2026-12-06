import Foundation

/// Resolve packaged resources before SwiftPM's development-path fallback.
/// This keeps a relocated .app independent of the developer's build directory.
enum AppResources {
    static let name = "PlatenMac_PlatenMac.bundle"
    static func packagedBundle(in appURL: URL) -> Bundle? {
        let candidates = [appURL.appendingPathComponent("Contents/Resources").appendingPathComponent(name),appURL.appendingPathComponent(name)]
        return candidates.lazy.compactMap { Bundle(url:$0) }.first
    }
    static let bundle: Bundle = packagedBundle(in:Bundle.main.bundleURL) ?? Bundle.module
}
