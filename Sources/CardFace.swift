import AppKit
import SwiftUI

/// A card as it is printed. `width` is that of the usual card, and `part` what belongs to
/// its place. While the picture is downloaded, the same facts stand there.
struct CardFace: View {
    let card: Card
    let width: CGFloat
    var part = FaceShape.box
    var created = false
    var changed: () -> Void = {} // another shape, once it is on screen
    @State private var image: NSImage?
    @State private var missing = false
    @State private var late = false // reading it from the disk takes only a moment

    var body: some View {
        let k = width/FaceShape.box.width, size = CGSize(width:part.width*k,height:part.height*k)
        ZStack(alignment:.topLeading) {
            if let image = image ?? CardArt.shared.cached(card.id) {
                Image(nsImage:image).resizable().interpolation(.high)
                    .frame(width:FaceShape.image.width*k,height:FaceShape.image.height*k)
                    // Some pictures have a stray line in their last corner.
                    .mask(alignment:.topLeading) { Rectangle().frame(width:FaceShape.image.width*k,height:740*k) }
                    .offset(x:-part.minX*k,y:-part.minY*k)
            } else if late || missing {
                PlainCard(card:card,size:size,created:created,loading:!missing)
            }
        }
        .frame(width:size.width,height:size.height,alignment:.topLeading)
        .onChange(of:image) { changed() }
        .onChange(of:late) { changed() }
        .onAppear {
            guard image == nil else { return }
            CardArt.shared.lookup(card) { found in
                image = found
                missing = found == nil
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.15) { late = true }
        }
        .accessibilityElement(children:.ignore).accessibilityLabel(card.helpText)
    }
}

/// What a card says, while its picture is on the way or if there is none.
private struct PlainCard: View {
    let card: Card
    let size: CGSize
    let created: Bool
    let loading: Bool
    @State private var art: NSImage?

    private var kind: String {
        guard card.dbfId > 0 else { return "" }
        let info = card.info
        var text = [card.kind]
        if let attack = info?.attack, let health = info?.health ?? info?.durability { text.append("\(attack)/\(health)") }
        else if card.type != "HERO", let health = info?.durability ?? info?.health { text.append("耐久 \(health)") }
        if let armor = info?.armor { text.append("护甲 \(armor)") }
        return text.joined(separator:" · ")
    }
    var body: some View {
        let s = size.width/190
        VStack(alignment:.leading,spacing:7*s) {
            HStack(spacing:6*s) {
                Mana(card:card,scale:1.05*s)
                Text(card.name).font(.system(size:14*s,weight:.bold)).foregroundStyle(Ink.text).lineLimit(2).minimumScaleFactor(0.7)
            }.frame(height:32*s)
            if card.dbfId > 0 {
                ZStack {
                    Ink.rail
                    // Portraits have an empty border of up to 15% on both sides.
                    if let art { Image(nsImage:art).resizable().scaledToFill().scaleEffect(1.45) }
                }
                .frame(width:size.width-22*s,height:64*s).clipShape(RoundedRectangle(cornerRadius:4*s))
                HStack(spacing:5*s) {
                    if let rank = card.rarity { RarityGem(rarity:rank).frame(width:12*s,height:12*s) }
                    Text(kind).font(.system(size:11.5*s,weight:.semibold)).foregroundStyle(card.rarity?.nameColor ?? Ink.gold)
                }
            }
            if created { Text(CreatedMark.meaning).font(.system(size:11*s,weight:.medium)).foregroundStyle(Ink.aqua) }
            Text(card.dbfId == 0 ? Card.missing : Related.oneLine(card.info?.text ?? ""))
                .font(.system(size:13*s)).lineSpacing(2*s).minimumScaleFactor(0.6).foregroundStyle(Ink.text)
            Spacer(minLength:0)
            if loading && card.dbfId > 0 {
                Text("卡面下载中…").font(.system(size:10*s)).foregroundStyle(Ink.dim)
            }
        }
        .padding(11*s).frame(width:size.width,height:size.height,alignment:.topLeading)
        .background(LinearGradient(colors:[Ink.tile,Ink.bg],startPoint:.top,endPoint:.bottom),in:RoundedRectangle(cornerRadius:10*s))
        .overlay(RoundedRectangle(cornerRadius:10*s).strokeBorder((card.rarity?.stone ?? Ink.gold).opacity(0.45),lineWidth:1))
        .onAppear {
            // Ten times smaller than the printed card, so it is there much sooner.
            CardArt.originals.lookup(card) { art = $0 }
        }
    }
}

/// The card of a row. Nothing is drawn behind it, so that it lies on the table like the
/// cards of the game. The shadow is that of its window, which follows the shape.
struct SingleFace: View {
    /// Some ornaments reach beyond the place of the card. This stays within the gap to its neighbours.
    static let rim: CGFloat = 5
    let card: Card
    let width: CGFloat
    let created: Bool
    var changed: () -> Void = {}

    /// The window for a card that takes this place on screen.
    static func window(_ rect: CGRect) -> CGRect { rect.insetBy(dx:-rim,dy:-rim) }
    var body: some View {
        let size = FaceShape.size(width,card)
        CardFace(card:card,width:width,part:FaceShape.slot(card),created:created,changed:changed)
            .frame(width:size.width,height:size.height)
            .padding(Self.rim).clipped()
    }
}

/// What the pointer changes while the faces of a use stay open.
final class FaceList: ObservableObject {
    let layout: FaceLayout
    @Published var page = 0
    @Published var lit: Int?
    init(_ layout: FaceLayout) { self.layout = layout }
    var cards: [Card] { layout.pages[page] }
    /// The next page should be there when somebody turns to it.
    func prepareNext() {
        if page+1 < layout.pages.count { CardArt.shared.prepare(layout.pages[page+1],first:true) }
    }
}

struct FacePanel: View {
    @ObservedObject var list: FaceList
    var body: some View {
        let layout = list.layout, s = layout.scale, cards = list.cards
        ZStack(alignment:.topLeading) {
            HStack(spacing:0) {
                Text(layout.title).font(.system(size:13*s,weight:.semibold)).foregroundStyle(Ink.gold)
                Spacer(minLength:6*s)
                Group {
                    if layout.pages.count > 1 { Text("滚轮翻页 \(list.page+1)/\(layout.pages.count)").foregroundStyle(Ink.gold) }
                    else if layout.enlarges { Text("停在牌上放大").foregroundStyle(Ink.dim) }
                }.font(.system(size:10.5*s,weight:.medium)).monospacedDigit()
            }.lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal,2*s).frame(width:layout.size.width-2*layout.inset,height:layout.head)
                .offset(x:layout.inset)
            ForEach(Array(cards.enumerated()),id:\.element.id) { i, card in
                let on = list.lit == i && layout.enlarges, rect = on ? layout.enlarged(i) : layout.rect(i)
                CardFace(card:card,width:rect.width)
                    .shadow(color:.black.opacity(on ? 0.85 : 0.3),radius:on ? 14*s : 3*s,y:on ? 4*s : 1*s)
                    .offset(x:rect.minX,y:rect.minY)
                    .zIndex(on ? 1 : 0)
            }
        }
        .frame(width:layout.size.width,height:layout.size.height,alignment:.topLeading)
        .animation(.easeOut(duration:0.12),value:list.lit)
        .imperialFrame(scale:s,opacity:0.97,unlocked:false)
    }
}

/// Fetches the faces that the cards of a deck can lead to before somebody looks for
/// them. The first cards of every use come first.
enum FaceSupply {
    private static var ready = ""

    static func prepare(for match: Match) {
        let key = CardArt.edition+match.id
        guard key != ready, !Related.shared.isEmpty else { return }
        ready = key
        CardArt.shared.prepare(faces(for:match))
    }
    static func faces(for match: Match) -> [Card] {
        let context = RelatedContext(match.data,deck:match.deck,mine:true,details:.shared)
        var soon: [Card] = [], then: [Card] = [], late: [Card] = []
        for card in (match.deck?.cards ?? [:]).sorted(by:cardOrder).map(\.0) {
            soon.append(card)
            for group in Related.shared.groups(for:card,in:context) {
                guard group.isLong else { soon += group.cards; continue }
                for share in group.shares(.shared).joined() {
                    then += share.cards.prefix(8)
                    late += share.cards.dropFirst(8)
                }
            }
        }
        // The opponent can have a secret up in any match.
        soon += HeroClass.all.flatMap { Related.shared.secrets(of:$0.id).map(\.card) }
        var seen = Set<String>()
        return (soon+then+late).filter { seen.insert($0.id).inserted }
    }
}
