import AppKit
import SwiftUI

/// Newspaper columns for the few cards that a hovered card can lead to. Drawing and
/// hit tests share these top-left coordinates. Effects are shown when they fit.
/// Otherwise long groups keep to names, on several pages if necessary.
struct RelatedLayout {
    struct Cell {
        let card: Card
        let tail: String? // copies left in the deck, or attack and health
        let text: String?
        let rect: CGRect
    }
    struct Label {
        enum Kind { case title, scope, section, note }
        let kind: Kind
        let text: String
        let rect: CGRect
    }
    struct Page {
        var cells: [Cell] = []
        var labels: [Label] = []
    }
    let scale: CGFloat
    let size: CGSize
    let pages: [Page]
    let row: CGFloat
    let hint: Bool
    var footer: CGFloat { hint ? 22*scale : 0 }

    private struct Item {
        var label: Label.Kind?
        var text: String?
        var card: Card?
        var tail: String?
        let height: CGFloat
    }
    private typealias Column = [(y: CGFloat, item: Item)]

    static func font(_ kind: Label.Kind?, _ s: CGFloat) -> NSFont {
        switch kind {
        case .title: return .systemFont(ofSize:13*s,weight:.semibold)
        case .section: return .systemFont(ofSize:11*s,weight:.semibold)
        case .scope, .note, nil: return .systemFont(ofSize:11*s)
        }
    }
    /// Space between the edge of a cell and its effect.
    static let margin: CGFloat = 7

    init?(_ groups: [RelatedGroup], room: CGSize, scale s: CGFloat, details: CardDetails) {
        let count = groups.reduce(0) { $0 + $1.cards.count }
        guard !groups.isEmpty else { return nil }
        scale = s
        row = round(24*s)
        hint = count > 6
        let inset = round(11*s), gap = round(9*s)
        let tallest = room.height - 2*inset - (hint ? 22*s : 0)
        var result: (columns: [Column], across: Int, width: CGFloat, height: CGFloat)?
        for detailed in [true,false] {
            let width = round((detailed ? 216 : 190)*s)
            let most = max(1,min(detailed ? 4 : 5,Int((room.width-2*inset+gap)/(width+gap))))
            if detailed, CGFloat(count)*row*1.9 > CGFloat(most)*tallest { continue }
            let items = Self.items(groups,width:width,row:row,scale:s,detailed:detailed,details:details)
            let total = items.reduce(0) { $0 + $1.height }
            // The lowest height at which everything fits in this many columns.
            var fits: [(across: Int, height: CGFloat, columns: [Column])] = []
            for across in 1...most {
                var height = max(total/CGFloat(across),items.map(\.height).max() ?? 0)
                while height <= tallest {
                    let columns = Self.flow(items,height:height,scale:s)
                    if columns.count <= across { fits.append((across,height,columns)); break }
                    height += 6*s
                }
            }
            func isWide(_ across: Int, _ height: CGFloat) -> Bool { CGFloat(across)*(width+gap) >= height*1.1 }
            if let best = fits.first(where:{ ($0.across == 1 && $0.height <= 390*s) || isWide($0.across,$0.height) }) ?? fits.last {
                result = (best.columns,best.columns.count,width,best.height)
                break
            }
            if !detailed { result = (Self.flow(items,height:tallest,scale:s),most,width,tallest) }
        }
        guard let result else { return nil }
        let across = result.across
        var pages: [Page] = []
        var bottom: CGFloat = 0
        for (i,column) in result.columns.enumerated() {
            if i % across == 0 { pages.append(Page()) }
            let x = inset + CGFloat(i % across)*(result.width+gap)
            for (y,item) in column {
                let rect = CGRect(x:x,y:inset+y,width:result.width,height:item.height)
                bottom = max(bottom,rect.maxY)
                if let card = item.card {
                    pages[pages.count-1].cells.append(Cell(card:card,tail:item.tail,text:item.text,rect:rect))
                } else if let kind = item.label, let text = item.text {
                    pages[pages.count-1].labels.append(Label(kind:kind,text:text,rect:rect))
                }
            }
        }
        self.pages = pages
        // Every page has the same size, so turning one doesn't move the panel.
        size = CGSize(width:2*inset+CGFloat(across)*(result.width+gap)-gap,height:ceil(bottom+inset+(hint ? 22*s : 0)))
    }

    static func height(_ text: String, _ font: NSFont, width: CGFloat) -> CGFloat {
        ceil(NSAttributedString(string:text,attributes:[.font:font]).boundingRect(
            with:CGSize(width:width,height:.greatestFiniteMagnitude),options:[.usesLineFragmentOrigin,.usesFontLeading]).height)
    }

    private static func items(_ groups: [RelatedGroup], width: CGFloat, row: CGFloat, scale s: CGFloat,
                              detailed: Bool, details: CardDetails) -> [Item] {
        var items: [Item] = []
        func add(_ kind: Label.Kind, _ text: String, space: CGFloat) {
            items.append(Item(label:kind,text:text,height:height(text,font(kind,s),width:width-4*s)+space*s))
        }
        for group in groups {
            let n = group.copies.map { $0.values.reduce(0,+) } ?? group.cards.count
            add(.title,[group.title,group.phrase].filter { !$0.isEmpty }.joined(separator:" · "),space:3)
            if !group.scope.isEmpty { add(.scope,group.scope+(n > 0 ? " · \(n) 张" : ""),space:4) }
            if let note = group.note { add(.note,note,space:5) }
            let explained = detailed || group.cards.count <= 12
            for section in group.sections {
                if !section.title.isEmpty && group.sections.count > 1 { add(.section,section.title,space:7) }
                for card in section.cards {
                    let info = details.lookup(card)
                    var tail = group.copies?[card].map { "×\($0)" }
                    if tail == nil, let attack = info?.attack, let health = info?.health ?? info?.durability { tail = "\(attack)/\(health)" }
                    let effect = explained ? Related.oneLine(info?.text ?? "") : ""
                    let below = effect.isEmpty ? 0 : height(effect,font(nil,s),width:width-2*margin*s)+7*s
                    items.append(Item(text:effect.isEmpty ? nil : effect,card:card,tail:tail,height:row+below))
                }
            }
        }
        return items
    }

    private static func flow(_ items: [Item], height limit: CGFloat, scale s: CGFloat) -> [Column] {
        var columns: [Column] = [[]]
        var y: CGFloat = 0
        var section: Item?
        for (i,item) in items.enumerated() {
            // A heading stays with the first card below it.
            var need = item.height, next = i
            while items[next].label != nil, next+1 < items.count { next += 1; need += items[next].height }
            let above = y > 0 && item.label == .title ? 9*s : 0
            if y > 0, y+above+need > limit+0.5 {
                columns.append([])
                y = 0
                // Say again where we are, e.g. 野兽, at the top of the next column.
                if item.card != nil, let section { columns[columns.count-1].append((0,section)); y = section.height }
            } else { y += above }
            if item.label == .title { section = nil }
            if item.label == .section { section = item }
            columns[columns.count-1].append((y,item))
            y += item.height
        }
        return columns
    }
}

/// What the pointer changes while a list stays open.
final class RelatedList: ObservableObject {
    let layout: RelatedLayout
    @Published var page = 0
    @Published var lit: Int?
    init(_ layout: RelatedLayout) { self.layout = layout }
    var cells: [RelatedLayout.Cell] { layout.pages[page].cells }
}

/// A card in a list, with its effect below if there is room.
struct RelatedCell: View {
    let card: Card
    let tail: String?
    let text: String?
    let size: CGSize
    let row: CGFloat
    let scale: CGFloat
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            CardLine(card:card,tail:tail,scale:scale,showHelp:false,light:true).frame(width:size.width,height:row)
            if let text {
                Text(text).font(Font(RelatedLayout.font(nil,scale))).foregroundStyle(Color(hex:0xd3d2d0))
                    .fixedSize(horizontal:false,vertical:true)
                    .padding(.horizontal,RelatedLayout.margin*scale).padding(.top,1*scale)
            }
        }.frame(width:size.width,height:size.height,alignment:.topLeading)
    }
}

struct RelatedPanel: View {
    @ObservedObject var list: RelatedList
    private var layout: RelatedLayout { list.layout }
    private var s: CGFloat { layout.scale }

    private func color(_ kind: RelatedLayout.Label.Kind) -> Color {
        switch kind {
        case .title: return Ink.gold
        case .section: return Ink.text
        case .scope, .note: return Ink.dim
        }
    }

    var body: some View {
        let page = layout.pages[list.page]
        ZStack(alignment:.topLeading) {
            ForEach(page.labels.indices,id:\.self) { i in
                let label = page.labels[i]
                Text(label.text).font(Font(RelatedLayout.font(label.kind,s))).foregroundStyle(color(label.kind))
                    .fixedSize(horizontal:false,vertical:true)
                    .frame(width:label.rect.width-4*s,height:label.rect.height,alignment:label.kind == .section ? .bottomLeading : .topLeading)
                    .offset(x:label.rect.minX+2*s,y:label.rect.minY-(label.kind == .section ? 2*s : 0))
            }
            ForEach(page.cells.indices,id:\.self) { i in
                let cell = page.cells[i]
                RelatedCell(card:cell.card,tail:cell.tail,text:cell.text,size:cell.rect.size,row:layout.row,scale:s)
                    .offset(x:cell.rect.minX,y:cell.rect.minY)
            }
            if let lit = list.lit, page.cells.indices.contains(lit) {
                let rect = page.cells[lit].rect
                RoundedRectangle(cornerRadius:4*s).strokeBorder(Ink.gold,lineWidth:1.4)
                    .frame(width:rect.width,height:rect.height).offset(x:rect.minX,y:rect.minY)
            }
            if layout.hint {
                HStack(spacing:0) {
                    Text("停在一张牌上，看它的卡面")
                    Spacer(minLength:6*s)
                    if layout.pages.count > 1 { Text("滚轮翻页 \(list.page+1)/\(layout.pages.count)").foregroundStyle(Ink.gold) }
                }.font(.system(size:10.5*s,weight:.medium)).foregroundStyle(Ink.dim).lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.horizontal,13*s).frame(width:layout.size.width,height:layout.footer)
                    .offset(y:layout.size.height-layout.footer-3*s)
            }
        }
        .frame(width:layout.size.width,height:layout.size.height,alignment:.topLeading)
        .imperialFrame(scale:s,opacity:0.98,unlocked:false)
    }
}
