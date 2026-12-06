import SwiftUI
import AppKit

struct DraftStatusView: View {
    @ObservedObject var session: DraftSession
    var focused = false
    var onModalChange: ((Bool) -> Void)? = nil
    @State private var details = false
    @Environment(\.platenTheme) private var theme
    var body: some View {
        Group {
            if let message = session.state.errorMessage {
                Button { details = true } label: {
                    Label(value:session.state.title, systemImage: "exclamationmark.circle")
                        .foregroundStyle(theme == .gothicRomance ? Color(hex: 0xEE8893) : Color(red: 0.9, green: 0.65, blue: 0.4))
                }.buttonStyle(.plain).popover(isPresented: $details) {
                    VStack(alignment: .leading, spacing: 14) {
                        VText(value:session.state.title).font(.headline)
                        VText(value:message).textSelection(.enabled)
                        VText(value:session.canEdit ? "Изменения остаются в памяти. При ошибке записи приложение не закроет письмо." : "Исходный файл не изменён. Ввод недоступен до успешного восстановления.")
                        Button(value:session.canEdit ? "Повторить сохранение" : "Повторить восстановление") { session.retry(); details = false }
                    }.padding(20).frame(width: 360)
                }
            } else if !focused {
                VText(value:session.state.title).foregroundStyle(theme.palette.text.opacity(0.62))
            }
        }.onAppear { if !session.canEdit { details = true } }
            .onChange(of: details) { onModalChange?($0) }
            .onDisappear { onModalChange?(false) }
            .font(.system(size: 9, design: .monospaced)).vHelp(value:session.state.errorMessage ?? "Локальное автосохранение на этом Mac")
    }
}

@MainActor
final class DraftWindowDelegate: NSObject, NSWindowDelegate {
    let original: NSWindowDelegate?
    let session: DraftSession
    private let onFailure: (NSWindow, String) -> Void
    init(session: DraftSession, original: NSWindowDelegate?, onFailure: ((NSWindow, String) -> Void)? = nil) {
        self.session = session
        self.original = original
        self.onFailure = onFailure ?? Self.presentFailure
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard original?.windowShouldClose?(sender) ?? true else { return false }
        guard session.flush() else {
            onFailure(sender, session.state.errorMessage ?? "Запись не завершена.")
            return false
        }
        return true
    }
    private static func presentFailure(_ window: NSWindow, _ message: String) {
        guard window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = Localizer.current("Не удалось сохранить письмо")
        alert.informativeText = Localizer.current(message) + Localizer.current("\nОкно осталось открытым. Повторите сохранение после устранения ошибки.")
        alert.addButton(withTitle: Localizer.current("Вернуться к письму"))
        alert.beginSheetModal(for: window)
    }
    // Preserve SwiftUI's existing window delegate behavior.
    override func responds(to selector: Selector!) -> Bool { super.responds(to: selector) || (original?.responds(to: selector) ?? false) }
    override func forwardingTarget(for selector: Selector!) -> Any? { original }
}

private final class DraftWindowHookView: NSView {
    var attach: ((NSWindow?) -> Void)?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        attach?(window)
    }
}

struct DraftWindowBridge: NSViewRepresentable {
    let session: DraftSession
    final class Coordinator {
        weak var window: NSWindow?
        var proxy: DraftWindowDelegate?
        let session: DraftSession
        init(session: DraftSession) { self.session = session }
        @MainActor func attach(_ next: NSWindow?) {
            if window === next, let proxy, next?.delegate === proxy { return }
            detach()
            guard let next else { return }
            let proxy = DraftWindowDelegate(session: session, original: next.delegate)
            self.window = next
            self.proxy = proxy
            next.delegate = proxy
        }
        @MainActor func detach() {
            if let window, let proxy, window.delegate === proxy { window.delegate = proxy.original }
            window = nil
            proxy = nil
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(session: session) }
    func makeNSView(context: Context) -> NSView {
        let view = DraftWindowHookView()
        view.attach = { [weak coordinator = context.coordinator] window in coordinator?.attach(window) }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { [weak view, weak coordinator = context.coordinator] in coordinator?.attach(view?.window) }
    }
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.detach() }
}

@MainActor
final class DraftAppDelegate: NSObject, NSApplicationDelegate {
    var session: DraftSession?
    var onFailure: ((String) -> Void)?
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.async { AppBrand.updateApplicationMenu(NSApp.mainMenu) }
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        AppBrand.updateApplicationMenu(NSApp.mainMenu)
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard session?.flush() == false else { return .terminateNow }
        if let onFailure {
            onFailure(session?.state.errorMessage ?? "Не удалось завершить запись.")
            return .terminateCancel
        }
        let alert = NSAlert()
        alert.messageText = Localizer.current("Выход отменён: письмо не сохранено")
        alert.informativeText = Localizer.current(session?.state.errorMessage ?? "Не удалось завершить запись.") + Localizer.current("\nТекст остался в приложении. Повторите сохранение после устранения ошибки.")
        alert.addButton(withTitle: Localizer.current("Продолжить работу"))
        alert.runModal()
        return .terminateCancel
    }
}
