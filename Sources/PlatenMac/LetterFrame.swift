import SwiftUI

enum FrameStyle: String, Codable, CaseIterable, Identifiable {
    case none, thorns, roses, victorian
    var id: Self { self }
    var title: String { switch self { case .none: return "Без рамки"; case .thorns: return "Тонкие шипы"; case .roses: return "Бордовые розы"; case .victorian: return "Викторианский орнамент" } }
}
struct LetterFrameGeometry {
    let size: CGSize
    var bounds: CGRect { CGRect(x: 16, y: 112, width: max(0,size.width-32), height: max(0,EditorLayout(size:size).railY-174)) }
    // Decorative work occupies only these edge strips, never the writing area.
    var strips: [CGRect] {
        let b = bounds
        return [CGRect(x:b.minX-9,y:b.minY-9,width:32,height:b.height+18), CGRect(x:b.maxX-23,y:b.minY-9,width:32,height:b.height+18), CGRect(x:b.minX,y:b.minY-9,width:b.width,height:20), CGRect(x:b.minX,y:b.maxY-2,width:b.width,height:11)]
    }
}
/// Original vector strokes and petals. Paper and border never follow the carriage.
struct LetterFrameView: View {
    let style: FrameStyle
    let dark: Bool
    var preview = false
    var body: some View {
        GeometryReader { geometry in
            if style != .none {
                Canvas { context, size in
                    let rect = preview ? CGRect(origin: .zero, size: size).insetBy(dx: 10, dy: 10) : LetterFrameGeometry(size:size).bounds
                    let bronze = Color(hex: dark ? 0xB59A79 : 0x725143)
                    let stroke = bronze.opacity(style == .victorian ? 0.58 : 0.45)
                    var outline = Path()
                    outline.addRoundedRect(in:rect,cornerSize:CGSize(width:3,height:3))
                    context.stroke(outline,with:.color(stroke),lineWidth:0.65)
                    let spacing: CGFloat = preview ? 22 : 38
                    if style == .thorns {
                        for x in [rect.minX,rect.maxX] {
                            let direction: CGFloat = x == rect.minX ? 1 : -1
                            for y in stride(from:rect.minY+14,to:rect.maxY-7,by:spacing) {
                                var thorn = Path()
                                thorn.move(to:CGPoint(x:x,y:y+5)); thorn.addLine(to:CGPoint(x:x+direction*7,y:y-4)); thorn.addLine(to:CGPoint(x:x+direction*2,y:y+3))
                                context.stroke(thorn,with:.color(stroke),lineWidth:0.7)
                            }
                        }
                    }
                    for x in [rect.minX,rect.maxX] {
                        for y in [rect.minY,rect.maxY] {
                            if style == .roses {
                                for ring in 0..<3 {
                                    let radius = CGFloat(8-ring*2)
                                    for petal in 0..<5 {
                                        var layer = context
                                        layer.translateBy(x:x,y:y)
                                        layer.rotate(by:.radians(Double(petal) * .pi * 2 / 5 + Double(ring) * 0.6))
                                        let shape = Path(ellipseIn:CGRect(x:-radius,y:-radius/2,width:radius*1.6,height:radius))
                                        layer.fill(shape,with:.color(Color(hex:ring == 0 ? 0x43141E : 0x921F32)))
                                        layer.stroke(shape,with:.color(bronze.opacity(0.3)),lineWidth:0.5)
                                    }
                                }
                            } else if style == .victorian {
                                var flourish = Path()
                                let dx: CGFloat = x == rect.minX ? 1 : -1
                                let dy: CGFloat = y == rect.minY ? 1 : -1
                                flourish.move(to:CGPoint(x:x,y:y+dy*19))
                                flourish.addCurve(to:CGPoint(x:x+dx*9,y:y+dy*4),control1:CGPoint(x:x+dx*13,y:y+dy*15),control2:CGPoint(x:x-dx*3,y:y))
                                flourish.addCurve(to:CGPoint(x:x+dx*19,y:y),control1:CGPoint(x:x+dx*14,y:y+dy*13),control2:CGPoint(x:x+dx*15,y:y-dy*3))
                                context.stroke(flourish,with:.color(stroke),lineWidth:0.9)
                            }
                        }
                    }
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}
