import SwiftUI

/// Top-left coordinates shared by SwiftUI drawing, hover hit tests and the
/// outgoing row, including the last copy that has already left the next list.
struct DeckLayout {
    struct Slot {
        let card: Card
        let count: Int?
        let turn: Int?
        let rect: CGRect
        let fontScale: CGFloat
        var created = false
        var hint: String? = nil
        var isOut = false // a secret that can't be up
    }
    let format: PanelFormat
    var scale: CGFloat { format.scale }
    let width, height, recordY, clockY, damageY, top, noteY, handY, usedY, footerY: CGFloat
    let deck: [Slot], hand: [Slot], used: [Slot]
    let played, skip: Int // all that we played, and how many of the latest are scrolled away
    let note: String?
    let emptyLabel: String
    let footer: String?
    let match: Match

    init(_ m: Match, format f: PanelFormat, unlocked: Bool, skip wanted: Int = 0) {
        match = m
        format = f
        let d = m.data
        let s = f.scale
        width = f.width
        recordY = f.top
        clockY = recordY + 2*f.record
        damageY = clockY + f.timer
        let damage = 2*f.damage + round(4*s)
        top = damageY + damage
        emptyLabel = m.deck == nil ? "等待套牌" : "牌库为空"
        if m.deck == nil { note = "未识别套牌，请在主窗口导入" }
        else if let warning = d.warning { note = warning }
        else if let n = m.deck?.unlisted, n > 0 { note = "\(n) 张新卡未收录，请更新数据" }
        else if d.unknown > 0 { note = "另有 \(d.unknown) 张未知卡牌" }
        else { note = nil }
        footer = f.preview ? (unlocked ? "拖动调整位置" : "浮窗预览") : (unlocked ? "⌃⌥L 锁定位置" : nil)
        let fixed = top + f.inset + (note == nil ? 0 : f.note) + (footer == nil ? 0 : f.footer)
        let cards = d.sortedRemaining
        let plays = d.ownPlays ?? []
        // Shrink history before squeezing the deck. A long opening list must
        // always fit, so only a deck of mostly single copies may grow further.
        let minRow = 24*s
        // The damage comes on top, so that nothing below gets less room for it.
        let cap = min(f.limit, max(f.height + damage, fixed + CGFloat(cards.count)*minRow))
        let room = cap - fixed - (cards.isEmpty ? f.empty : 0)
        // Our hand and what we played may go on below that, down to the edge of the screen.
        let bottom = max(cap,f.depth)
        let deep = room + bottom - cap
        // To list our hand and what we played last, all rows can get lower, but not below what is legible.
        let least = min(minRow,max(21*s,19))
        // From left to right. Prints of the same card share a name, an effect and a row.
        var held: [(card: Card, count: Int)] = []
        for card in d.hand ?? [] {
            if let i = held.firstIndex(where: { $0.card.name == card.name }) { held[i].count += 1 }
            else { held.append((card,1)) }
        }
        let kept = Array(held.prefix(max(0,Int((deep-f.recent)/least)-cards.count)))
        let rows = cards.count + kept.count
        // What we played takes the rest below a whole hand: more than three
        // cards only as long as the type keeps its size.
        let rest = room - (kept.isEmpty ? 0 : f.recent)
        func fit(_ height: CGFloat) -> Int { max(0,min(plays.count,Int((rest-f.recent)/height)-rows)) }
        var n = kept.count < held.count ? 0 : max(fit(26*s),min(3,fit(least)))
        var row = min(f.row, (rest-(n == 0 ? 0 : f.recent)) / CGFloat(max(1,rows+n)))
        // Further down, there is no need for smaller type. After that, it all goes to what we played.
        let all = rest + deep - room
        if kept.count == held.count { n = max(n,min(3,plays.count,Int((all-f.recent)/least)-rows)) }
        if held.count+plays.count > 0 {
            let most = (all-(n == 0 ? 0 : f.recent)) / CGFloat(max(1,rows+n))
            row = min(max(row,26*s),most)
        }
        if n > 0 { n = max(n,min(plays.count,Int((all-f.recent)/row+0.001)-rows)) }
        let text = min(s,row/26)
        let begin = top
        deck = cards.enumerated().map { i, pair in
            Slot(card:pair.0,count:pair.1,turn:nil,rect:f.line(y:begin+row*CGFloat(i),height:row),fontScale:text)
        }
        noteY = top + (cards.isEmpty ? f.empty : row*CGFloat(cards.count))
        handY = noteY + (note == nil ? 0 : f.note)
        let first = handY + (kept.isEmpty ? 0 : f.recent)
        hand = kept.enumerated().map { i, held in
            Slot(card:held.card,count:held.count,turn:nil,rect:f.line(y:first+row*CGFloat(i),height:row),fontScale:text)
        }
        usedY = first + row*CGFloat(kept.count)
        let latest = usedY + (n == 0 ? 0 : f.recent)
        // Going back only changes what these rows show, never where anything is.
        let past = max(0,min(wanted,plays.count-n))
        played = plays.count
        skip = past
        used = plays.dropLast(past).suffix(n).reversed().enumerated().map { i, play in
            Slot(card:play.card,count:nil,turn:play.turn,rect:f.line(y:latest+row*CGFloat(i),height:row),fontScale:text)
        }
        let end = latest + row*CGFloat(n)
        let foot = (footer == nil ? 0 : f.footer) + f.inset
        height = min(bottom,ceil(end+foot))
        footerY = height-foot
    }

    func hit(_ p: CGPoint) -> Slot? { (deck + hand + used).first { $0.rect.contains(p) } }
    /// Where the wheel goes back through what we played, with the heading. Nothing if all of it shows.
    var scrollArea: CGRect? {
        guard let last = used.last, used.count < played else { return nil }
        return CGRect(x:0,y:usedY,width:width,height:last.rect.maxY-usedY)
    }
    var usedLabel: String {
        if used.count == played { return "\(played) 张" }
        let part = skip == 0 ? "最近 \(used.count) 张" : skip == played-used.count ? "最早 \(used.count) 张" : "之前的牌"
        return part + " · 共 \(played) 张"
    }
    func source(_ card: Card) -> Slot? {
        deck.first { $0.card.id == card.id } ?? deck.first {
            $0.card.id == "CORE_" + card.id || card.id == "CORE_" + $0.card.id
        }
    }
    func screenFrame(_ slot: Slot, in frame: CGRect) -> CGRect {
        CGRect(x: frame.minX + slot.rect.minX, y: frame.maxY - slot.rect.maxY, width: slot.rect.width, height: slot.rect.height)
    }
}

/// Separates the parts of a sidebar.
struct PanelHeading: View {
    let icon: String
    let title: String
    let detail: String
    let format: PanelFormat
    var body: some View {
        let s = format.scale
        HStack(spacing:5*s) {
            Image(systemName:icon)
            Text(title).fixedSize()
            Spacer(minLength:4*s)
            Text(detail).foregroundStyle(Ink.dim).lineLimit(1).minimumScaleFactor(0.75)
        }
        .font(.system(size:11*s,weight:.semibold)).foregroundStyle(Ink.gold)
        .frame(width:format.lineWidth,height:format.recent)
    }
}

struct DeckPanel: View {
    let layout: DeckLayout
    let opacity: Double
    let unlocked: Bool
    let stats: Stats
    let lethal: Lethal
    private var s: CGFloat { layout.scale }
    private var m: Match { layout.match }
    private var f: PanelFormat { layout.format }
    private func lines(_ slots: [DeckLayout.Slot]) -> some View {
        ForEach(slots.indices, id: \.self) { i in
            let slot = slots[i]
            CardLine(card: slot.card, count: slot.count, turn: slot.turn, scale: slot.fontScale, showHelp: false)
                .frame(width: slot.rect.width, height: slot.rect.height)
                .offset(x: slot.rect.minX, y: slot.rect.minY)
        }
    }
    private func heading(_ icon: String, _ title: String, _ detail: String, y: CGFloat) -> some View {
        PanelHeading(icon:icon,title:title,detail:detail,format:f)
            .overlay(alignment:.top) { Rectangle().fill(Ink.stroke).frame(height:1) }
            .offset(x:f.inset,y:y)
    }
    var body: some View {
        ZStack(alignment: .topLeading) {
            PanelHeader(title:"我的牌库",count:"\(m.data.myDeckCount) 张",subtitle:m.title,
                        hand:m.data.myHandCount,unlocked:unlocked,format:f)
            VStack(spacing:0) {
                DeckRecord(title:m.deck == nil ? "天梯胜率" : "本套牌胜率",tally:stats.tally(of:m.deck),format:f)
                DeckRecord(title:"对" + (HeroClass.name(m.data.opponentClass) ?? "手职业") + "胜率",
                           tally:stats.tally(of:m.deck,against:m.data.opponentClass),format:f)
            }.offset(x:f.inset,y:layout.recordY)
            TurnBar(clock:m.data.clock,match:m.data.outcome,format:f).offset(x:f.inset,y:layout.clockY)
            DamageRows(lethal:m.data.outcome == .playing ? lethal : .opening,format:f).offset(x:f.inset,y:layout.damageY)
            if layout.deck.isEmpty {
                Text(layout.emptyLabel).font(.system(size: 12*s)).foregroundStyle(Ink.dim)
                    .frame(width: layout.width, height: f.empty).offset(y: layout.top)
            }
            lines(layout.deck)
            if let note = layout.note {
                Text(note).font(.system(size:11*s)).foregroundStyle(Ink.gold).lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width:f.lineWidth,height:f.note).offset(x:f.inset,y:layout.noteY)
            }
            if !layout.hand.isEmpty {
                heading("hand.raised","手牌","\(m.data.hand?.count ?? 0) 张",y:layout.handY)
                lines(layout.hand)
            }
            if !layout.used.isEmpty {
                heading("checkmark.rectangle","已使用",layout.usedLabel,y:layout.usedY)
                lines(layout.used)
                if layout.scrollArea != nil {
                    // In the margin, so that the rows keep their width.
                    let top = layout.used[0].rect.minY, room = layout.used.last!.rect.maxY-top, width = max(2,round(3*s))
                    let bar = max(12*s,room*CGFloat(layout.used.count)/CGFloat(layout.played))
                    Capsule().fill(Ink.gold.opacity(0.6)).frame(width:width,height:bar)
                        .offset(x:layout.width-(f.inset+width)/2,
                                y:top+(room-bar)*CGFloat(layout.skip)/CGFloat(layout.played-layout.used.count))
                }
            }
            if let footer = layout.footer {
                Text(footer).font(.system(size:10.5*s,weight:.medium)).foregroundStyle(unlocked ? Ink.gold : Ink.dim)
                    .frame(width:f.lineWidth,height:f.footer,alignment:.bottom)
                    .overlay(alignment:.top) { Rectangle().fill(Ink.stroke).frame(height:1) }
                    .offset(x:f.inset,y:layout.footerY)
            }
        }
        .frame(width:layout.width,height:layout.height,alignment:.topLeading)
        .imperialFrame(scale:s,opacity:opacity,unlocked:unlocked)
        .environment(\.colorScheme,.dark)
    }
}
