import SwiftUI
import AppKit

/// Original Vespera artwork: vines, thorns and burgundy roses. No external graphic files.
struct AppIconArtwork: View {
    var body: some View {
        Canvas { context,size in
            let s = size.width/1024
            context.scaleBy(x:s,y:s)
            let base = Path(roundedRect:CGRect(x:38,y:38,width:948,height:948),cornerRadius:210)
            context.fill(base,with:.color(Color(hex:0x171416)))
            context.stroke(Path(roundedRect:CGRect(x:70,y:70,width:884,height:884),cornerRadius:180),with:.color(Color(hex:0xB59A79).opacity(0.5)),lineWidth:7)
            for side in [-1.0,1.0] {
                var vine = Path()
                vine.move(to:CGPoint(x:512,y:888))
                vine.addCurve(to:CGPoint(x:512+side*240,y:180),control1:CGPoint(x:512+side*390,y:790),control2:CGPoint(x:512+side*410,y:300))
                context.stroke(vine,with:.color(Color(hex:0xB59A79).opacity(0.75)),style:StrokeStyle(lineWidth:11,lineCap:.round))
                for index in 0..<5 {
                    let y = 330+Double(index)*92
                    let x = 512+side*(320-abs(y-510)*0.14)
                    var thorn = Path()
                    thorn.move(to:CGPoint(x:x,y:y+24)); thorn.addLine(to:CGPoint(x:x+side*45,y:y-28)); thorn.addLine(to:CGPoint(x:x+side*3,y:y-2)); thorn.closeSubpath()
                    context.fill(thorn,with:.color(Color(hex:0xB59A79).opacity(0.7)))
                }
            }
            context.draw(Text("V").font(.system(size:455,weight:.regular,design:.serif)).foregroundColor(Color(hex:0xE4D5BE)),at:CGPoint(x:512,y:440))
            for center in [CGPoint(x:300,y:240),CGPoint(x:730,y:775)] {
                for ring in 0..<3 {
                    let radius = Double(76-ring*20)
                    for petal in 0..<5 {
                        var layer = context
                        let angle = Double(petal)*2 * .pi/5+Double(ring)*0.7
                        layer.translateBy(x:center.x+cos(angle)*radius*0.35,y:center.y+sin(angle)*radius*0.35)
                        layer.rotate(by:.radians(angle))
                        let shape = Path(ellipseIn:CGRect(x:-radius,y:-radius*0.55,width:radius*1.65,height:radius*1.1))
                        layer.fill(shape,with:.color(Color(hex:ring == 0 ? 0x43141E : 0x921F32)))
                        layer.stroke(shape,with:.color(Color(hex:0xB59A79).opacity(0.3)),lineWidth:3)
                    }
                }
            }
        }
    }
}

@MainActor enum AppStoreProof {
    static func write(to directory: URL) async throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        try await CarriageGalleryProof.render(AnyView(AppIconArtwork()),name:"AppIcon-1024",size:CGSize(width:1024,height:1024),to:directory)
        for language in AppLanguage.allCases {
            let store = LanguageStore(preferences:MemoryAppearancePreferences()); store.language = language
            for expanded in [false,true] {
                try await CarriageGalleryProof.render(AnyView(AboutVesperaView(licensesInitiallyExpanded:expanded).vesperaLocalized(store:store)),name:"about-\(language.rawValue)\(expanded ? "-licenses" : "")",size:CGSize(width:560,height:640),to:directory)
            }
        }
    }
}
