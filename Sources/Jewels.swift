import SwiftUI

enum CardRarity: String, CaseIterable {
    case common = "COMMON", rare = "RARE", epic = "EPIC", legendary = "LEGENDARY"

    var label: String {
        switch self {
        case .common: return "普通"
        case .rare: return "稀有"
        case .epic: return "史诗"
        case .legendary: return "传说"
        }
    }
    var stone: Color {
        switch self {
        case .common: return Color(hex:0xe6ecf7)
        case .rare: return Color(hex:0x239cff)
        case .epic: return Color(hex:0xc353ff)
        case .legendary: return Color(hex:0xff8a12)
        }
    }
    var nameColor: Color {
        switch self {
        case .common: return Color(hex:0xfff9ee)
        case .rare: return Color(hex:0x92d6ff)
        case .epic: return Color(hex:0xebb2ff)
        case .legendary: return Color(hex:0xffc269)
        }
    }
}

extension Card {
    var rarity: CardRarity? { info?.rarity.flatMap(CardRarity.init(rawValue:)) }
}

/// Different cuts keep the four jewels distinguishable even without colour.
/// The geometry is drawn in one pass at the display scale of the current panel.
struct RarityGem: View {
    let rarity: CardRarity

    var body: some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2
            context.translateBy(x: size.width/2, y: size.height/2)
            context.scaleBy(x: radius, y: radius)
            let color = rarity.stone
            let vertices: [CGPoint]
            switch rarity {
            case .common:
                vertices = [.init(x:0,y:-0.87),.init(x:0.66,y:0),.init(x:0,y:0.87),.init(x:-0.66,y:0)]
            case .rare:
                vertices = [.init(x:0,y:-0.97),.init(x:0.72,y:-0.46),.init(x:0.72,y:0.45),
                            .init(x:0,y:0.97),.init(x:-0.72,y:0.45),.init(x:-0.72,y:-0.46)]
            case .epic:
                vertices = (0..<8).map { i in
                    let a = Double(i) * .pi / 4 - 3 * .pi / 8
                    return CGPoint(x:0.87*cos(a),y:0.98*sin(a))
                }
            case .legendary:
                vertices = (0..<10).map { i in
                    let a = Double(i) * .pi / 5 - .pi / 2
                    let r = i.isMultiple(of:2) ? 1.08 : 0.56
                    return CGPoint(x:r*cos(a),y:r*sin(a))
                }
            }
            var outline = Path()
            outline.addLines(vertices)
            outline.closeSubpath()
            context.stroke(outline,with:.color(.black.opacity(0.90)),style:.init(lineWidth:0.35,lineJoin:.round))
            context.stroke(outline,with:.color(rarity == .legendary ? Ink.gold : color),style:.init(lineWidth:0.16,lineJoin:.round))
            context.fill(outline,with:.color(color))
            let center = CGPoint(x:-0.12,y:-0.14)
            for i in vertices.indices {
                let a = vertices[i], b = vertices[(i+1) % vertices.count]
                var facet = Path()
                facet.addLines([a,b,center])
                facet.closeSubpath()
                let light = -0.16 * (a.x+b.x) - 0.22 * (a.y+b.y)
                context.fill(facet, with:.color(light > 0 ? .white.opacity(light) : .black.opacity(-light * 0.84)))
            }
            let table = outline.applying(.init(scaleX:0.48,y:0.48)).offsetBy(dx:-0.07,dy:-0.09)
            context.fill(table, with:.linearGradient(Gradient(colors:[.white.opacity(0.97),color]),startPoint:.init(x:-0.30,y:-0.38),endPoint:.init(x:0.22,y:0.29)))
        }.aspectRatio(1,contentMode:.fit)
            .accessibilityLabel(rarity.label)
    }
}

struct RarityGuide: View {
    var body: some View {
        HStack(spacing:12) {
            ForEach(CardRarity.allCases, id:\.self) { rank in
                HStack(spacing:3) {
                    RarityGem(rarity:rank).frame(width:14,height:14)
                    Text(rank.label).font(.system(size:11.5, weight:.medium)).foregroundStyle(rank.nameColor)
                }
            }
        }.fixedSize().accessibilityElement(children:.ignore)
            .accessibilityLabel("普通白色，稀有蓝色，史诗紫色，传说橙色")
    }
}

/// The mana well is deliberately quieter than the faceted rarity gem.
struct Mana: View {
    let card: Card
    let scale: CGFloat
    var body: some View {
        Text(card.dbfId == 0 ? "?" : String(card.cost))
            .font(.system(size:(card.cost >= 10 ? 11.3 : 13.2)*scale,weight:.bold,design:.rounded))
            .foregroundStyle(Color(hex:0xc1e4ff)).lineLimit(1).minimumScaleFactor(0.6)
            .frame(width:22*scale,height:22*scale)
            .background(LinearGradient(colors:[Color(hex:0x27446a),Color(hex:0x1b2d46)],
                                       startPoint:.top,endPoint:.bottom),in:Circle())
            .overlay(Circle().strokeBorder(Color(hex:0x6198c4).opacity(0.45),lineWidth:0.7*scale))
    }
}
