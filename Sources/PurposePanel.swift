import AppKit
import SwiftUI

/// The first look at a long list: what its cards are good for, and how likely each
/// use is to come up. Short lists of the same card stand below. Drawing and hit
/// tests share these top-left coordinates.
struct PurposeLayout {
    struct Row {
        enum Target: Equatable {
            case use(PurposeShare, group: Int)
            case whole(group: Int) // a short list that doesn't fit in here
            case card(Card)

            /// The same line after a draw, when the numbers can be different.
            func isSame(as other: Target) -> Bool {
                if case .use(let a,let i) = self, case .use(let b,let j) = other { return a.purpose == b.purpose && i == j }
                return self == other
            }
        }
        let target: Target
        let tail: String?
        let text: String?
        let rect: CGRect
    }
    struct Label {
        enum Kind { case title, scope, head, rule, hint }
        let kind: Kind
        let text: String
        let trailing: String
        let rect: CGRect
    }
    let groups: [RelatedGroup]
    let scale: CGFloat
    let size: CGSize
    let rows: [Row]
    let labels: [Label]

    private struct Item {
        let height: CGFloat
        var row: (target: Row.Target, tail: String?, text: String?)?
        var label: (kind: Label.Kind, text: String, trailing: String)?
    }

    static func font(_ kind: Label.Kind?, _ s: CGFloat) -> NSFont {
        switch kind {
        case .title: return .systemFont(ofSize:13*s,weight:.semibold)
        case .head, .hint: return .systemFont(ofSize:10.5*s,weight:.medium)
        case .scope, .rule, nil: return .systemFont(ofSize:11*s)
        }
    }

    /// Only for cards with at least one long list.
    init?(_ groups: [RelatedGroup], height limit: CGFloat, scale s: CGFloat, details: CardDetails) {
        guard groups.contains(where:\.isLong) else { return nil }
        self.groups = groups
        scale = s
        let inset = round(11*s), gap = round(12*s), width = round(200*s), foot = round(21*s)
        let tallest = limit-2*inset-foot
        var blocks = groups.indices.map { Self.items(groups[$0],index:$0,width:width,scale:s,explained:true,details:details) }
        func height(_ block: [Item]) -> CGFloat { block.reduce(0) { $0+$1.height } }
        if blocks.reduce(-gap,{ $0+height($1)+gap }) > tallest {
            blocks = groups.indices.map { Self.items(groups[$0],index:$0,width:width,scale:s,explained:false,details:details) }
        }
        var rows: [Row] = [], labels: [Label] = []
        var x = inset, y: CGFloat = 0, bottom: CGFloat = 0
        for block in blocks {
            if y > 0 {
                y += gap
                if y+height(block) > tallest { x += width+gap; y = 0 }
            }
            for item in block {
                let rect = CGRect(x:x,y:inset+y,width:width,height:item.height)
                if let row = item.row { rows.append(Row(target:row.target,tail:row.tail,text:row.text,rect:rect)) }
                if let label = item.label { labels.append(Label(kind:label.kind,text:label.text,trailing:label.trailing,rect:rect)) }
                y += item.height
            }
            bottom = max(bottom,y)
        }
        labels.append(Label(kind:.hint,text:"停在一类上，直接看这些牌",trailing:"",
                            rect:CGRect(x:inset,y:inset+bottom+3*s,width:x+width-inset,height:foot)))
        size = CGSize(width:x+width+inset,height:ceil(inset+bottom+foot+7*s))
        self.rows = rows
        self.labels = labels
    }

    private static func items(_ group: RelatedGroup, index: Int, width: CGFloat, scale s: CGFloat,
                              explained: Bool, details: CardDetails) -> [Item] {
        var items: [Item] = []
        func add(_ kind: Label.Kind, _ text: String, _ trailing: String = "", space: CGFloat) {
            let height = RelatedLayout.height(text.isEmpty ? " " : text,font(kind,s),width:width-4*s)
            items.append(Item(height:height+space*s,label:(kind,text,trailing)))
        }
        add(.title,[group.title,group.phrase].filter { !$0.isEmpty }.joined(separator:" · "),space:3)
        if !group.scope.isEmpty { add(.scope,group.scope+" · \(group.cards.count) 张",space:2) }
        guard group.isLong else {
            if !explained, group.cards.count > 2 {
                items.append(Item(height:round(23*s),row:(.whole(group:index),"\(group.cards.count) 张",nil)))
                return items
            }
            for card in group.cards {
                let info = details.lookup(card)
                let effect = Related.oneLine(info?.text ?? "")
                let below = effect.isEmpty ? 0 : RelatedLayout.height(effect,font(nil,s),width:width-2*RelatedLayout.margin*s)+7*s
                var tail: String?
                if let attack = info?.attack, let health = info?.health ?? info?.durability { tail = "\(attack)/\(health)" }
                items.append(Item(height:round(24*s)+below,row:(.card(card),tail,effect.isEmpty ? nil : effect)))
            }
            return items
        }
        if group.summoned { add(.scope,"直接召唤到场上，不触发战吼",space:2) }
        if group.way == .types, let note = group.note { add(.scope,note,space:2) } // explains the chances
        add(.head,"能做什么",group.offersThree ? "三选一出现机会" : "占比",space:9)
        for (i,family) in group.shares(details).enumerated() {
            if i > 0 { items.append(Item(height:round(6*s),label:(.rule,"",""))) }
            for share in family { items.append(Item(height:round(23*s),row:(.use(share,group:index),nil,nil))) }
        }
        return items
    }
}

/// What the pointer changes while the overview stays open.
final class PurposeList: ObservableObject {
    let layout: PurposeLayout
    /// The row whose cards or face are shown, and the one under the pointer.
    @Published var lit: Int?
    @Published var under: Int?
    init(_ layout: PurposeLayout) { self.layout = layout }
}

struct PurposePanel: View {
    @ObservedObject var list: PurposeList
    private var layout: PurposeLayout { list.layout }
    private var s: CGFloat { layout.scale }

    private func use(_ share: PurposeShare, on: Bool) -> some View {
        let faint = share.purpose == .other
        return HStack(spacing:7*s) {
            Text(share.purpose.name).font(.system(size:12.5*s,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(on ? Ink.gold : faint ? Ink.dim : Ink.text).frame(width:80*s,alignment:.leading)
            Capsule().fill(.white.opacity(0.08)).frame(width:60*s,height:5*s)
                .overlay(alignment:.leading) {
                    Capsule().fill(faint ? Ink.dim.opacity(0.5) : Ink.gold).frame(width:max(3*s,60*s*share.chance),height:5*s)
                }
            Text(share.percent).font(.system(size:12.5*s,weight:.bold,design:.rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(faint ? Ink.dim : Color(hex:0xffe6b9)).frame(width:36*s,alignment:.trailing)
        }.padding(.horizontal,5*s)
    }
    private func whole(_ count: String, on: Bool) -> some View {
        HStack(spacing:0) {
            Text("看这些牌").foregroundStyle(on ? Ink.gold : Ink.text)
            Spacer(minLength:0)
            Text(count).foregroundStyle(Color(hex:0xffe6b9))
        }.font(.system(size:12.5*s,weight:.semibold)).padding(.horizontal,5*s)
    }
    private func label(_ label: PurposeLayout.Label) -> some View {
        let font = Font(PurposeLayout.font(label.kind,s))
        return Group {
            switch label.kind {
            case .title: Text(label.text).font(font).foregroundStyle(Ink.gold)
            case .scope: Text(label.text).font(font).foregroundStyle(Ink.dim)
            case .head:
                HStack { Text(label.text); Spacer(); Text(label.trailing) }.font(font).foregroundStyle(Ink.dim).padding(.horizontal,5*s)
            case .rule: Rectangle().fill(.white.opacity(0.07)).frame(height:1)
            case .hint: Text(label.text).font(font).foregroundStyle(Ink.dim)
            }
        }
        .fixedSize(horizontal:false,vertical:true)
        .frame(width:label.rect.width,height:label.rect.height,
               alignment:label.kind == .head ? .bottom : label.kind == .rule ? .center : label.kind == .hint ? .leading : .topLeading)
        .padding(.leading,label.kind == .title || label.kind == .scope || label.kind == .hint ? 2*s : 0)
    }

    var body: some View {
        ZStack(alignment:.topLeading) {
            ForEach(layout.labels.indices,id:\.self) { i in
                label(layout.labels[i]).offset(x:layout.labels[i].rect.minX,y:layout.labels[i].rect.minY)
            }
            ForEach(layout.rows.indices,id:\.self) { i in
                let row = layout.rows[i], on = list.lit == i
                Group {
                    switch row.target {
                    case .use(let share,_): use(share,on:on)
                    case .whole: whole(row.tail ?? "",on:on)
                    case .card(let card): RelatedCell(card:card,tail:row.tail,text:row.text,size:row.rect.size,row:round(24*s),scale:s)
                    }
                }
                .frame(width:row.rect.width,height:row.rect.height)
                .background(on ? Ink.gold.opacity(0.13) : list.under == i ? .white.opacity(0.07) : .clear,in:RoundedRectangle(cornerRadius:4*s))
                .overlay(RoundedRectangle(cornerRadius:4*s).strokeBorder(on ? Ink.gold : .clear,lineWidth:1.2))
                .offset(x:row.rect.minX,y:row.rect.minY)
            }
        }
        .frame(width:layout.size.width,height:layout.size.height,alignment:.topLeading)
        .imperialFrame(scale:s,opacity:0.98,unlocked:false)
    }
}
