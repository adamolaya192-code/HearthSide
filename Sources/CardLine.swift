import SwiftUI

/// A single continuous illustration across the entire row. The left side
/// carries the cost and the name, the unshaded area is reserved for the art.
private struct CardBanner: View {
    let card: Card
    /// Long lists skip the high-resolution art and its download.
    var light = false
    @State private var loaded: NSImage?
    @State private var detailed: FocusedArt?

    private func illustration(_ tile:NSImage, size:CGSize) -> some View {
        let hd = light ? nil : detailed ?? FocusedArt.cached(card.id)
        return Canvas { context, box in
            let h = box.height, w = box.width
            let span = min(w,max(w*0.7,4.76*h))
            let focalX = w*0.695
            let density = span/256
            let strip = CGRect(x:focalX-168*density,y:(h-59*density)/2,width:span,height:59*density)
            // Paint through the edges even when the row is unusually wide.
            // Soft peripheral colour carries the artwork behind long names.
            if !light {
                context.drawLayer { base in
                    base.addFilter(.blur(radius:6))
                    base.draw(Image(nsImage:tile),in:CGRect(x:-w*0.71,y:-h*0.37,width:w*1.94,height:h*1.74))
                }
            }
            context.drawLayer { faces in
                faces.draw(Image(nsImage:tile),in:strip)
                if let hd {
                    let factor = density/hd.focus.scale
                    let bounds = CGRect(x:focalX-hd.focus.x*factor,y:h/2-hd.focus.y*factor,
                                        width:512*factor,height:512*factor)
                    faces.draw(Image(nsImage:hd.image),in:bounds)
                }
                faces.blendMode = .destinationIn
                // Feather inside the source picture, even on a wide dashboard:
                // the outermost part of some cards is white padding.
                let mask = Gradient(stops:[
                    .init(color:.clear,location:0),
                    .init(color:.black,location:0.20),
                    .init(color:.black,location:0.80),
                    .init(color:.clear,location:1)])
                faces.fill(Path(CGRect(origin:.zero,size:box)),with:.linearGradient(mask,
                    startPoint:CGPoint(x:strip.minX+90*density,y:0),endPoint:CGPoint(x:strip.minX+241*density,y:0)))
            }
        }.frame(width:size.width,height:size.height)
    }

    var body: some View {
        GeometryReader { box in
            let w = box.size.width, h = box.size.height
            let shade = Color(hex:0x11151c)
            ZStack {
                if let tile = loaded ?? CardArt.strips.cached(card.id) {
                    if tile.size.width > 3*tile.size.height {
                        illustration(tile,size:box.size)
                    } else {
                        Image(nsImage:tile).resizable().scaledToFill().frame(width:w,height:h).clipped()
                    }
                } else {
                    Ink.tile
                }
                if light { Ink.tile.opacity(0.18) }
                LinearGradient(stops:[
                    .init(color:shade.opacity(0.76),location:0),
                    .init(color:shade.opacity(0.84),location:0.21),
                    .init(color:shade.opacity(0.69),location:0.41),
                    .init(color:shade.opacity(0.28),location:0.56),
                    .init(color:.clear,location:0.67),
                    .init(color:.clear,location:0.82),
                    .init(color:shade.opacity(0.44),location:0.93),
                    .init(color:shade.opacity(0.78),location:1)
                ],startPoint:.leading,endPoint:.trailing)
            }.frame(width:w,height:h).clipped()
        }
        .onAppear {
            CardArt.strips.lookup(card) { tile in
                loaded = tile
                if !light, let tile { FocusedArt.lookup(card,tile:tile) { detailed = $0 } }
            }
        }
        .accessibilityHidden(true)
    }
}

struct CardLine: View {
    let card: Card
    var count: Int? = nil
    var turn: Int? = nil
    var tail: String? = nil // e.g. 3/4
    var created = false
    var hint: String? = nil // a second line, e.g. what sets off a secret
    var scale: CGFloat = 1
    var showHelp = true
    var illustrated = true
    var light = false
    var snug = false // keeps the size of the type in a narrow row, and gives up some of the art
    var isOut = false // in grey
    @AppStorage("showCardStrips") private var showArt = true

    var body: some View {
        GeometryReader { box in
            let w = box.size.width
            let s = snug ? min(scale,box.size.height/25) : min(scale,w/224,box.size.height/25)
            let rank = card.rarity
            let art = showArt && illustrated
            let height = box.size.height - min(4*s,box.size.height*0.12)
            let twoLines = height >= 30*s
            // A slim row has no space for a second line, so let the name reach
            // further into the shaded side of the art instead.
            let reach = light ? 0.74 : box.size.height < 37*s ? 0.63 : 0.525
            let marks = (created ? 14*s : 0) + (tail != nil || turn != nil || count != nil ? (turn ?? 0 > 9 ? 26 : 23)*s : 0)
            let labelWidth = snug ? max(1,w-47*s-marks) : art ? max(1,w*(hint == nil ? reach : 0.84)-50*s) : max(1,w-88*s)
            HStack(spacing:0) {
                Mana(card:card,scale:snug ? 0.93*s : s).padding(.horizontal,(snug ? 3 : 5)*s)
                if rank != nil || !light {
                    Group {
                        if let rank { RarityGem(rarity:rank) }
                        else { Color.clear.accessibilityHidden(true) }
                    }.frame(width:(snug ? 11 : 13)*s,height:(snug ? 11 : 13)*s).padding(.trailing,(snug ? 4 : 5)*s)
                }
                VStack(alignment:.leading,spacing:0) {
                    Text(card.name)
                        .font(.system(size:(hint == nil ? 13 : 12.5)*s,weight:.semibold))
                        .foregroundStyle(Color(hex:created ? 0xc3c8d4 : 0xfff9ef)).lineLimit(twoLines && hint == nil ? 2 : 1)
                        .minimumScaleFactor(0.77).allowsTightening(true)
                    if let hint {
                        Text(hint).font(.system(size:10.5*s,weight:.medium)).foregroundStyle(Ink.gold)
                            .lineLimit(1).minimumScaleFactor(0.77)
                    }
                }
                .shadow(color:.black,radius:1.4,y:1)
                .frame(width:labelWidth,height:height,alignment:.leading).clipped()
                Spacer(minLength:0)
                if created { CreatedMark(scale:snug ? 0.93*s : s) }
                if let tail = tail ?? turn.map({ "T" + String($0) }) {
                    Text(tail).font(.system(size:11*s,weight:.bold,design:.rounded))
                        .monospacedDigit().foregroundStyle(Color(hex:0xffe6b9))
                        .lineLimit(1).minimumScaleFactor(0.7).frame(width:(light ? 34 : snug ? 22 : 27)*s,alignment:.trailing)
                        .shadow(color:.black,radius:1.8,y:1)
                } else if let count {
                    Text("×" + String(count)).font(.system(size:12*s,weight:.bold,design:.rounded))
                        .monospacedDigit().foregroundStyle(count > 1 ? Color(hex:0xffdd9e) : .white)
                        .lineLimit(1).minimumScaleFactor(0.7).frame(width:25*s,alignment:.trailing)
                        .shadow(color:.black,radius:1.8,y:1)
                }
            }
            .padding(.trailing,(snug ? 5 : 7)*s)
            .frame(width:w,height:height)
            .background {
                if art { CardBanner(card:card,light:light).id(card.id) }
                else { Ink.tile }
            }
            .clipShape(RoundedRectangle(cornerRadius:4*s,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:4*s,style:.continuous).strokeBorder(.white.opacity(0.085),lineWidth:0.6))
            .frame(width:w,height:box.size.height)
        }
        .saturation(isOut ? 0 : 1).opacity(isOut ? 0.5 : 1)
        .accessibilityElement(children:.combine)
        .accessibilityValue(isOut ? "已排除" : "")
        .help(showHelp ? card.helpText + (created ? "\n" + CreatedMark.meaning : "") : "")
    }
}

/// Generated, discovered or stolen, so it says nothing about the opponent's deck list.
struct CreatedMark: View {
    static let meaning = "衍生牌，不在对手的原套牌中"
    let scale: CGFloat
    var body: some View {
        Text("衍").font(.system(size:10.5*scale,weight:.bold)).foregroundStyle(Ink.aqua)
            .frame(width:15*scale,height:15*scale)
            .background(Ink.bg.opacity(0.82),in:RoundedRectangle(cornerRadius:3*scale))
            .overlay(RoundedRectangle(cornerRadius:3*scale).strokeBorder(Ink.aqua.opacity(0.55),lineWidth:0.7*scale))
            .accessibilityLabel(Self.meaning)
    }
}
