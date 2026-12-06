import SwiftUI
import AppKit

/// Display branding only. Persistence keys, module names and bundle identity remain unchanged.
enum AppBrand {
    static let name = "Vespera"
    static let subtitle = "A GOTHIC WRITING SANCTUARY"
    static let invitation = "Let your words bloom in the dark."
    @MainActor static func updateApplicationMenu(_ menu: NSMenu?, language: AppLanguage = Localizer.activeLanguage) {
        // Updating labels, rather than processName, preserves the preferences domain
        // even when the Swift package is run directly from Xcode.
        guard let root = menu?.items.first, let application = root.submenu else { return }
        let canonicalMenus = ["Правка","Файл","Окно","Справка","Письмо","Звук"]
        for item in menu?.items ?? [] {
            if let key = canonicalMenus.first(where:{item.title == $0 || item.title == Localizer.text($0,language:.en)}) { item.title = Localizer.text(key,language:language) }
        }
        root.title = name; application.title = name
        for item in application.items {
            if item.action == #selector(NSApplication.hide(_:)) { item.title = Localizer.text("Скрыть \(name)",language:language) }
            if item.action == #selector(NSApplication.terminate(_:)) { item.title = Localizer.text("Завершить \(name)",language:language) }
        }
        func updateActions(_ menu: NSMenu) {
            let actions: [(Selector,String)] = [(#selector(NSApplication.hideOtherApplications(_:)),"Скрыть остальные"),(#selector(NSApplication.unhideAllApplications(_:)),"Показать все"),(#selector(NSWindow.performClose(_:)),"Закрыть окно"),(#selector(NSWindow.performMiniaturize(_:)),"Свернуть"),(#selector(NSText.copy(_:)),"Скопировать"),(#selector(NSText.paste(_:)),"Вставить"),(#selector(NSText.cut(_:)),"Вырезать"),(#selector(NSText.selectAll(_:)),"Выделить всё")]
            for item in menu.items {
                if let key = actions.first(where:{$0.0 == item.action})?.1 { item.title = Localizer.text(key,language:language) }
                if let child = item.submenu { updateActions(child) }
            }
        }
        if let menu { updateActions(menu) }
    }
    @MainActor static func showAbout() {
        AboutVesperaWindow.shared.show()
    }
}

struct LaunchComposition {
    let size: CGSize
    var titleSize: CGFloat { min(148,max(82,size.width * 0.115)) }
    var title: CGRect { CGRect(x:44,y:size.height * 0.30,width:size.width-88,height:size.height * 0.23) }
    var subtitle: CGRect { CGRect(x:48,y:size.height * 0.54,width:size.width-96,height:24) }
    var invitation: CGRect { CGRect(x:48,y:size.height * 0.62,width:size.width-96,height:28) }
    var skip: CGRect { CGRect(x:(size.width-200)/2,y:size.height-62,width:200,height:34) }
    var railY: CGFloat { size.height * 0.81 }
}

@MainActor final class LaunchPresentation: ObservableObject {
    @Published private(set) var light = false
    @Published private(set) var title = false
    @Published private(set) var ornaments = false
    private(set) var completed = false
    private var started = false
    func finish(_ callback: () -> Void) {
        guard !completed else { return }
        completed = true
        callback()
    }
    func play(reduceMotion: Bool, finished: @escaping () -> Void) async {
        guard !started, !completed, !Task.isCancelled else { return }
        started = true
        do {
            if reduceMotion {
                light = true; title = true; ornaments = true
                try await Task.sleep(for:.milliseconds(220))
            } else {
                try await Task.sleep(for:.milliseconds(100))
                withAnimation(.easeInOut(duration:1.2)) { light = true }
                try await Task.sleep(for:.milliseconds(220))
                guard !completed else { return }
                withAnimation(.easeOut(duration:0.9)) { title = true }
                try await Task.sleep(for:.milliseconds(180))
                guard !completed else { return }
                withAnimation(.easeInOut(duration:1.0)) { ornaments = true }
                try await Task.sleep(for:.milliseconds(1750))
            }
            try Task.checkCancellation()
            finish(finished)
        } catch { /* Dismissing the splash cancels its task, not document loading. */ }
    }
}

/// Original vector border. Existing original rose/thorn paths are reused at the edges.
struct LaunchFlourishes: View {
    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                Canvas { context,size in
                    let inset: CGFloat = 25, corner: CGFloat = 54
                    var lines = Path()
                    for right in [false,true] {
                        for bottom in [false,true] {
                            let x = right ? size.width-inset : inset, y = bottom ? size.height-inset : inset
                            let dx: CGFloat = right ? -1 : 1, dy: CGFloat = bottom ? -1 : 1
                            lines.move(to:CGPoint(x:x,y:y+dy*corner))
                            lines.addLine(to:CGPoint(x:x,y:y))
                            lines.addLine(to:CGPoint(x:x+dx*corner,y:y))
                            lines.move(to:CGPoint(x:x+dx*7,y:y+dy*35))
                            lines.addQuadCurve(to:CGPoint(x:x+dx*35,y:y+dy*7),control:CGPoint(x:x+dx*9,y:y+dy*9))
                        }
                    }
                    context.stroke(lines,with:.color(Color(hex:0xB59A79).opacity(0.28)),lineWidth:0.65)
                }
                RoseAndThorns(roses:true,thorns:true).frame(width:84,height:195)
                    .rotationEffect(.degrees(-20)).position(x:48,y:size.height*0.71)
                RoseAndThorns(roses:true,thorns:true).frame(width:84,height:195)
                    .rotationEffect(.degrees(160)).position(x:size.width-48,y:size.height*0.29)
                HStack(spacing:10) {
                    Rectangle().frame(width:42,height:0.5)
                    Image(systemName:"sparkle").font(.system(size:11,weight:.ultraLight))
                    Rectangle().frame(width:42,height:0.5)
                }.foregroundStyle(Color(hex:0xB59A79).opacity(0.55))
                    .position(x:size.width/2,y:size.height*0.25)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

@MainActor enum BrandingProof {
    static let sizes = [CGSize(width:680,height:620),CGSize(width:900,height:700),CGSize(width:1200,height:800)]
    static func write(to directory: URL) async throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        for size in sizes {
            let host = NSHostingView(rootView:LaunchSplashView(still:true).frame(width:size.width,height:size.height))
            host.frame = NSRect(origin:.zero,size:size)
            let window = NSWindow(contentRect:host.frame,styleMask:[.borderless],backing:.buffered,defer:false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for:.milliseconds(200))
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds) else { throw LetterExportError.rendering }
            host.cacheDisplay(in:host.bounds,to:bitmap)
            guard let data = bitmap.representation(using:.png,properties:[:]) else { throw LetterExportError.rendering }
            try data.write(to:directory.appendingPathComponent("vespera-\(Int(size.width))x\(Int(size.height)).png"))
            window.contentView = nil
        }
    }
}
