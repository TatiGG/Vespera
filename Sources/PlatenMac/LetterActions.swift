import AppKit
import SwiftUI

extension LetterExportFormat {
    var menuTitle: String {
        switch self { case .png: return "PNG (.png)"; case .pdf: return "PDF (.pdf)"; case .txt: return "Текст (.txt)" }
    }
}

@MainActor final class LetterMenuActions: NSObject {
    var save: (LetterExportFormat) -> Void
    var copyText: () -> Void
    var share: (LetterExportFormat, NSView) -> Void
    weak var anchor: NSView?
    var language: AppLanguage?
    init(save: @escaping (LetterExportFormat) -> Void, copyText: @escaping () -> Void, share: @escaping (LetterExportFormat, NSView) -> Void) {
        self.save = save; self.copyText = copyText; self.share = share
    }
    @objc func saveItem(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let format = LetterExportFormat(rawValue:raw) else { return }
        save(format)
    }
    @objc func copyItem(_ sender: NSMenuItem) { copyText() }
    @objc func shareItem(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let format = LetterExportFormat(rawValue:raw), let anchor else { return }
        share(format,anchor)
    }
}

@MainActor enum LetterActionMenu {
    static let formats: [LetterExportFormat] = [.png,.pdf,.txt]
    static func make(actions: LetterMenuActions, language: AppLanguage = .ru) -> NSMenu {
        let menu = NSMenu(title:"Письмо")
        menu.autoenablesItems = false
        // NSPopUpButton with pullsDown uses its first item as the button's label.
        menu.addItem(NSMenuItem(title:"",action:nil,keyEquivalent:""))
        for (title,selector) in [("Сохранить",#selector(LetterMenuActions.saveItem(_:))),("Поделиться",#selector(LetterMenuActions.shareItem(_:)))] {
            if title == "Поделиться" {
                menu.addItem(.separator())
                let copy = NSMenuItem(title:"Скопировать текст",action:#selector(LetterMenuActions.copyItem(_:)),keyEquivalent:"")
                copy.target = actions
                menu.addItem(copy)
                menu.addItem(.separator())
            }
            let parent = NSMenuItem(title:title,action:nil,keyEquivalent:"")
            let children = NSMenu(title:title); children.autoenablesItems = false
            for format in formats {
                let item = NSMenuItem(title:format.menuTitle,action:selector,keyEquivalent:"")
                item.target = actions; item.representedObject = format.rawValue
                children.addItem(item)
            }
            parent.submenu = children; menu.addItem(parent)
        }
        func translate(_ menu: NSMenu) {
            for item in menu.items { item.title = Localizer.text(item.title,language:language); if let child = item.submenu { translate(child) } }
        }
        translate(menu)
        return menu
    }
}

/// Native menus provide the submenu arrows and normal mouse/keyboard navigation.
struct LetterActionButton: NSViewRepresentable {
    @Environment(\.vesperaLanguage) private var language
    var busy: Bool
    var tint: NSColor
    var save: (LetterExportFormat) -> Void
    var copyText: () -> Void
    var share: (LetterExportFormat, NSView) -> Void
    func makeCoordinator() -> LetterMenuActions { LetterMenuActions(save:save,copyText:copyText,share:share) }
    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame:.zero,pullsDown:true)
        button.menu = LetterActionMenu.make(actions:context.coordinator)
        button.isBordered = false; button.imagePosition = .imageOnly
        button.font = .monospacedSystemFont(ofSize:12,weight:.regular)
        (button.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        button.setAccessibilityLabel("Сохранить, скопировать или поделиться письмом")
        button.toolTip = "Сохранить, скопировать или поделиться"
        context.coordinator.anchor = button
        return button
    }
    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.save = save; context.coordinator.copyText = copyText; context.coordinator.share = share
        if context.coordinator.language != language {
            button.menu = LetterActionMenu.make(actions:context.coordinator,language:language)
            context.coordinator.language = language
        }
        button.setAccessibilityLabel(Localizer.text("Сохранить, скопировать или поделиться письмом",language:language))
        button.toolTip = Localizer.text("Сохранить, скопировать или поделиться",language:language)
        button.isEnabled = !busy
        button.contentTintColor = tint
        // Pull-down cells derive their label from item zero; setting button.image
        // alone is discarded when the cell synchronizes with its menu.
        let label = button.item(at:0)
        label?.title = ""
        label?.attributedTitle = NSAttributedString(string:"",attributes:[.font:NSFont.monospacedSystemFont(ofSize:12,weight:.regular),.foregroundColor:tint])
        label?.image = NSImage(systemSymbolName:busy ? "hourglass" : "square.and.arrow.up",accessibilityDescription:nil)?.withSymbolConfiguration(.init(pointSize:17,weight:.regular))
        button.selectItem(at:0)
        button.synchronizeTitleAndSelectedItem()
    }
}

enum LetterTransferError: LocalizedError {
    case clipboard, presentation
    var errorDescription: String? {
        switch self {
        case .clipboard: return "Не удалось скопировать текст в буфер обмена. Письмо не изменено."
        case .presentation: return "Не удалось открыть меню «Поделиться». Повторите действие из окна письма."
        }
    }
}

@MainActor enum LetterClipboard {
    static func copy(_ text: String, writer: ((String) -> Bool)? = nil) throws {
        let success: Bool
        if let writer { success = writer(text) }
        else { let pasteboard = NSPasteboard.general; pasteboard.clearContents(); success = pasteboard.setString(text,forType:.string) }
        guard success else { throw LetterTransferError.clipboard }
    }
}

/// A single share owns only its unique temporary directory. It never writes the source document.
@MainActor final class LetterShareFiles {
    let directory: URL
    let items: [URL]
    private init(directory: URL, items: [URL]) { self.directory = directory; self.items = items }
    func remove() { try? FileManager.default.removeItem(at:directory) }
    static func prepare(snapshot: LetterExportSnapshot, format: LetterExportFormat, root: URL = FileManager.default.temporaryDirectory.appendingPathComponent("PlatenMac-Share",isDirectory:true)) async throws -> LetterShareFiles {
        let files = FileManager.default
        let directory = root.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try files.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        do {
            let layout = format == .txt ? nil : try LetterExportLayout(snapshot:snapshot)
            let multiple = format == .png && (layout?.pageCount ?? 1) > 1
            let name = LetterExporter.suggestedName(snapshot.title) + (multiple ? " PNG" : "." + format.rawValue)
            let url = directory.appendingPathComponent(name,isDirectory:multiple)
            try await LetterExporter.write(snapshot:snapshot,format:format,to:url,layout:layout)
            try Task.checkCancellation()
            let items: [URL]
            if multiple {
                items = try files.contentsOfDirectory(at:url,includingPropertiesForKeys:nil,options:.skipsHiddenFiles).sorted {
                    $0.lastPathComponent.compare($1.lastPathComponent,options:.numeric) == .orderedAscending
                }
            } else { items = [url] }
            guard !items.isEmpty else { throw LetterExportError.rendering }
            return LetterShareFiles(directory:directory,items:items)
        } catch { try? files.removeItem(at:directory); throw error }
    }
}

/// Retained independently of the SwiftUI editor until the chosen service finishes.
@MainActor final class LetterSharePresentation: NSObject, @preconcurrency NSSharingServicePickerDelegate, NSSharingServiceDelegate {
    private static var active: [UUID: LetterSharePresentation] = [:]
    private let id = UUID()
    private let files: LetterShareFiles
    private let picker: NSSharingServicePicker
    private var service: NSSharingService?
    private var finished: ((Error?) -> Void)?
    init(files: LetterShareFiles, finished: @escaping (Error?) -> Void) {
        self.files = files; self.finished = finished
        picker = NSSharingServicePicker(items:files.items)
        super.init()
        picker.delegate = self
    }
    func show(from anchor: NSView) {
        Self.active[id] = self
        picker.show(relativeTo:anchor.bounds,of:anchor,preferredEdge:.minY)
    }
    private func finish(_ error: Error? = nil) {
        guard let completion = finished else { return }
        finished = nil
        picker.delegate = nil; service?.delegate = nil
        files.remove()
        Self.active.removeValue(forKey:id)
        completion(error)
    }
    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, delegateFor sharingService: NSSharingService) -> NSSharingServiceDelegate? {
        service = sharingService
        return self
    }
    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        if let service { self.service = service } else { finish() }
    }
    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) { finish() }
    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        let failure = error as NSError
        finish(failure.domain == NSCocoaErrorDomain && failure.code == NSUserCancelledError ? nil : error)
    }
}

@MainActor final class LetterSharingController: ObservableObject {
    @Published private(set) var busy = false
    func share(snapshot: LetterExportSnapshot, format: LetterExportFormat, from anchor: NSView, failed: @escaping (Error) -> Void) {
        guard !busy else { return }
        busy = true
        Task { @MainActor [weak anchor] in
            do {
                let files = try await LetterShareFiles.prepare(snapshot:snapshot,format:format)
                guard let anchor, anchor.window != nil else { files.remove(); throw LetterTransferError.presentation }
                let presentation = LetterSharePresentation(files:files) { [weak controller = self] error in
                    controller?.busy = false
                    if let error { failed(error) }
                }
                presentation.show(from:anchor)
            } catch { busy = false; failed(error) }
        }
    }
}
