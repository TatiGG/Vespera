import SwiftUI
import AppKit

@MainActor enum FocusProof {
    static func write(to directory: URL, readFocus: () -> Bool) async throws {
        // QA only: samples are never played by this command.
        let samples = AtmosphericSynthesis.samples()
        try TypewriterSynthesis.waveData(samples).write(to:directory.appendingPathComponent("atmosphere-source-loop.wav"),options:.atomic)
        try await Task.sleep(for:.milliseconds(100))
        let menu = NSApp.mainMenu
        func find(in menu: NSMenu?) -> NSMenuItem? {
            for item in menu?.items ?? [] {
                if item.keyEquivalent.lowercased() == "f", item.keyEquivalentModifierMask.contains(.command), item.keyEquivalentModifierMask.contains(.shift) { return item }
                if let found = find(in:item.submenu) { return found }
            }
            return nil
        }
        let item = find(in:menu)
        menu?.update()
        let before = readFocus()
        let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[.command,.shift],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:0,context:nil,characters:"F",charactersIgnoringModifiers:"f",isARepeat:false,keyCode:3)!
        let handled = item != nil && menu?.performKeyEquivalent(with:event) == true
        try await Task.sleep(for:.milliseconds(100))
        menu?.update()
        let after = readFocus()
        if before != after { _ = menu?.performKeyEquivalent(with:event) }
        let result: [String:Any] = ["shortcutItemFound":item != nil,"menuHandledCmdShiftF":handled,"beforeState":before,"afterState":after,"bindingChanged":before != after,"note":"Invokes the production main-menu key equivalent against isolated in-memory preferences. Physical keyboard and panel interactions still need manual verification."]
        try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]).write(to:directory.appendingPathComponent("SHORTCUT-CHECK.json"),options:.atomic)
    }
}
