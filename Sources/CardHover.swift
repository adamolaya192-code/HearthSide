import AppKit
import SwiftUI

extension Card {
    var info: CardInfo? { CardDetails.shared.lookup(self) }
    var kind: String {
        ["MINION":"随从","SPELL":"法术","WEAPON":"武器","LOCATION":"地标","HERO":"英雄","HERO_POWER":"英雄技能"][type] ?? "卡牌"
    }
    var attributes: String {
        var text = [rarity?.label, kind].compactMap { $0 }
        if let v = info?.attack { text.append("攻击 \(v)") }
        if let v = info?.health { text.append("生命 \(v)") }
        if let v = info?.durability { text.append("耐久 \(v)") }
        if let v = info?.armor { text.append("护甲 \(v)") }
        return text.joined(separator: "  ·  ")
    }
    static let missing = "卡牌数据里还没有这张牌，可在设置中更新。"
    var helpText: String {
        if dbfId == 0 { return name + "\n" + Card.missing }
        return [name + "  ·  \(cost) 费", attributes, info?.text ?? ""].filter { !$0.isEmpty }.joined(separator:"\n")
    }
}

/// All temporary panels are nonactivating, including when the tracker is unlocked.
/// One that the pointer can enter keeps clicks to itself. Otherwise they would
/// press whatever the game has below it.
final class PopoverPanel: NSPanel {
    init(_ name: String, takesClicks: Bool = false) {
        super.init(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        title = name
        isOpaque = false
        backgroundColor = .clear
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces,.stationary,.ignoresCycle,.fullScreenAuxiliary,.canJoinAllApplications]
        isFloatingPanel = true
        hidesOnDeactivate = false
        level = .init(rawValue:NSWindow.Level.floating.rawValue + 4)
        ignoresMouseEvents = !takesClicks
        hasShadow = true
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show<V: View>(_ view: V, position:(CGSize)->CGPoint) {
        let host = NSHostingView(rootView:view.environment(\.colorScheme,.dark))
        host.sizingOptions = [.intrinsicContentSize]
        contentView = host
        let fit = host.fittingSize
        let size = CGSize(width:ceil(fit.width), height:ceil(fit.height))
        setFrame(CGRect(origin:position(size),size:size).integral,display:true)
        alphaValue = 1
        if !isVisible { orderFrontRegardless() }
    }
}

/// Something with rows, which shows the one that the open popups belong to.
protocol RowMarking: AnyObject {
    func mark(_ row: CGRect?)
}

/// Lies over a card row in the main window for CardHover. It only draws an outline,
/// and clicks and scrolling go to the list.
final class CardSpot: NSView, RowMarking {
    static let all = NSHashTable<CardSpot>.weakObjects()
    weak var hover: CardHover?
    var card: Card?
    var match: Match?
    var created = false
    var mine = true

    override init(frame: NSRect) {
        super.init(frame:frame)
        clipsToBounds = true // otherwise visibleRect is as large as the whole list
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.borderColor = NSColor(Ink.gold).cgColor
        Self.all.add(self)
    }
    func mark(_ row: CGRect?) { layer?.borderWidth = row == nil ? 0 : 1.5 }
    required init?(coder: NSCoder) { nil }
    /// The visible part of the row, on screen.
    var place: CGRect? {
        guard let window, window.isVisible, !visibleRect.isEmpty else { return nil }
        return window.convertToScreen(convert(visibleRect,to:nil))
    }
    var list: CGRect? {
        enclosingScrollView.flatMap { scroll in window?.convertToScreen(scroll.convert(scroll.bounds,to:nil)) }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.mouseMoved,.activeInActiveApp,.inVisibleRect],owner:self))
    }
    override func mouseEntered(with event: NSEvent) { hover?.wake() }
    override func mouseMoved(with event: NSEvent) { hover?.wake() }
}

struct HoverSpot: NSViewRepresentable {
    let hover: CardHover?
    let match: Match
    let card: Card
    let created: Bool
    let mine: Bool
    func makeNSView(context: Context) -> CardSpot { CardSpot() }
    func updateNSView(_ spot: CardSpot, context: Context) {
        spot.hover = hover
        spot.match = match
        spot.card = card
        spot.created = created
        spot.mine = mine
    }
}

private struct HoverKey: EnvironmentKey { static let defaultValue: CardHover? = nil }
extension EnvironmentValues {
    var cardHover: CardHover? {
        get { self[HoverKey.self] }
        set { self[HoverKey.self] = newValue }
    }
}

/// Shows the card under the pointer, and right next to it what its effect can lead to.
/// The pointer can go on into all of that: resting on a use shows its cards, resting on
/// a card in a list shows its face. It disappears as soon as the pointer is neither on a
/// row nor in there. The sidebars and the main window share it.
final class CardHover {
    private struct Hit {
        let owner: AnyObject & RowMarking // the sidebar, or the row itself in the main window
        let place: CGRect // a card stays open when its sidebar moves, but not when its list scrolls
        let rect: CGRect // the row on screen
        var frame: CGRect // the list around it, which stays uncovered
        var area: CGRect
        let card: Card
        let created: Bool
        let mine: Bool
        var match: Match
        var inSidebar: Bool { owner is NSWindow }
        func isSame(as other: Hit) -> Bool { owner === other.owner && place == other.place && card.id == other.card.id }
    }
    /// What the pointer can rest on inside the lists.
    private enum Spot: Equatable {
        case line(Int) // a line of the overview that opens the cards for a use
        case extra(Int) // a card right in the overview
        case card(Int) // a card in a short list
        case part(Int) // a card for the chosen use
    }

    private lazy var panel = PopoverPanel("卡牌详情")
    private lazy var listPanel = PopoverPanel("关联卡牌",takesClicks:true)
    private lazy var partPanel = PopoverPanel("同类卡牌",takesClicks:true)
    private var timer: Timer?
    private var layout: DeckLayout?
    private weak var deck: (NSWindow & RowMarking)?
    private weak var opponent: (NSWindow & RowMarking)?
    private var opponentSlots: [DeckLayout.Slot] = []
    private var area: CGRect = .zero
    private var showsFaces = true
    private var showsRelated = true

    private var pointer = CGPoint.zero
    private var trail: [(time: Double, point: CGPoint)] = [] // of the last moment
    private var waiting: (hit: Hit, since: Double)? // a row that the pointer has just reached
    private var candidate: Hit? // the row whose popups are open
    private var gone: Double? // when the pointer left the rows and the lists
    private var crossing: Double? // since when it has been above or below the card, in front of its list
    private var face: (card: Card, created: Bool, rect: CGRect)? // the single card and its place

    private var context: RelatedContext? // what the lists were made for, even if they came out empty
    private var groups: [RelatedGroup] = []
    private var list: RelatedList? // a few cards with their effects
    private var uses: PurposeList? // or an overview of many
    private var part: FaceList? // with the cards for one use
    private var isBeyond = false // those stand next to the overview, and the single card stays
    private var spot: Spot?
    private var reached = 0.0
    private var picked: Card?
    private var monitors: [Any] = []
    private var travel: CGFloat = 0
    private var turned = 0.0
    /// Rows of a sidebar that the wheel moves at this point. It doesn't turn pages there.
    var rowsScroll: (CGPoint) -> Bool = { _ in false }
    var location: CGPoint {
        #if UI_CHECK
        if let testLocation { return testLocation }
        #endif
        return NSEvent.mouseLocation
    }

    func configure(faces: Bool, related: Bool) {
        if faces != showsFaces || related != showsRelated { clear() }
        showsFaces = faces
        showsRelated = related
    }
    func track(_ layout: DeckLayout, in source: NSWindow & RowMarking, opponent: NSWindow & RowMarking,
               opponentSlots: [DeckLayout.Slot], area: CGRect) {
        if self.layout?.match.id != layout.match.id { clear() }
        self.layout = layout
        self.deck = source
        self.opponent = opponent
        self.opponentSlots = opponentSlots
        self.area = area
        start()
        check()
        // A draw changes what is left to find in the deck, even while the pointer is in a list.
        if let target = candidate, let window = target.owner as? NSWindow {
            candidate?.match = layout.match
            candidate?.frame = window.frame
            candidate?.area = area
            // The row can have moved up, or be gone with its last copy.
            let slots = window === source ? layout.deck+layout.hand+layout.used : opponentSlots
            target.owner.mark(slots.filter { $0.card.id == target.card.id }
                .min { abs($0.rect.minY-target.place.minY) < abs($1.rect.minY-target.place.minY) }?.rect)
        }
        if let context, let candidate, context != current(for:candidate) { showLists(); render() }
    }
    /// Something else opens in the same place.
    func close() { clear() }
    /// The sidebars are gone. The rows of the main window still work.
    func stop() {
        deck = nil
        opponent = nil
        opponentSlots = []
        layout = nil
        if (candidate ?? waiting?.hit)?.inSidebar == true { clear() }
    }
    /// The pointer moves over a row of the main window.
    func wake() {
        guard showsFaces, timer == nil else { return }
        start()
        check()
    }
    private func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval:1/30, repeats:true) { [weak self] _ in self?.check() }
        RunLoop.main.add(timer,forMode:.common)
        self.timer = timer
    }
    private func clear() {
        waiting = nil
        gone = nil
        crossing = nil
        guard let old = candidate else { return }
        old.owner.mark(nil)
        candidate = nil
        context = nil
        groups = []
        closePart()
        list = nil
        uses = nil
        face = nil
        listPanel.orderOut(nil)
        panel.orderOut(nil)
        watchWheel()
    }

    private func hit(_ point: CGPoint) -> Hit? {
        if let layout {
            for panel in [deck,opponent] {
                guard let panel, panel.isVisible, panel.frame.contains(point) else { continue }
                let frame = panel.frame, mine = panel === deck
                let local = CGPoint(x:point.x-frame.minX,y:frame.maxY-point.y)
                return (mine ? layout.hit(local) : opponentSlots.first { $0.rect.contains(local) }).map {
                    Hit(owner:panel,place:$0.rect,rect:layout.screenFrame($0,in:frame),frame:frame,area:area,
                        card:$0.card,created:$0.created,mine:mine,match:layout.match)
                }
            }
        }
        // Like a tooltip, only in the active app and never through another window or a sheet.
        guard showsFaces, NSApp.isActive,
              let spot = CardSpot.all.allObjects.first(where: { $0.hover === self && $0.place?.contains(point) == true }),
              let place = spot.place, let card = spot.card, let match = spot.match,
              let window = spot.window, let screen = window.screen,
              NSWindow.windowNumber(at:point,belowWindowWithWindowNumber:0) == window.windowNumber else { return nil }
        return Hit(owner:spot,place:place,rect:place,frame:spot.list ?? place,area:screen.visibleFrame,
                   card:card,created:spot.created,mine:spot.mine,match:match)
    }
    #if UI_CHECK
    var testLocation: CGPoint?
    var testList: RelatedList? { list }
    var testUses: PurposeList? { uses }
    var testPart: FaceList? { part }
    var testPicked: Card? { picked }
    var testFace: (card: Card, created: Bool, rect: CGRect)? { face }
    var testState: String {
        "waiting \(waiting.map { ProcessInfo.processInfo.systemUptime-$0.since } ?? -1) s, shown \(candidate?.card.name ?? "-"), \(groups.count) lists, " +
        "card \(face != nil) \(panel.isVisible) \(panel.frame), list \(list != nil || uses != nil) \(listPanel.isVisible) \(listPanel.frame), " +
        "part \(part != nil), pointer \(pointer), buttons \(NSEvent.pressedMouseButtons), active \(NSApp.isActive)"
    }
    var testRunning: Bool { timer != nil }
    var testShown: Card? { candidate?.card }
    #endif
    func check() {
        let p = location
        let now = ProcessInfo.processInfo.systemUptime
        let moved = p != pointer
        pointer = p
        trail.removeAll { now-$0.time > 0.12 }
        trail.append((now,p))
        let inside = isInside(p)
        guard NSEvent.pressedMouseButtons == 0 else {
            if !inside { clear() }
            return
        }
        if inside {
            guard isAlive else { clear(); return }
            gone = nil
            crossing = nil
            waiting = nil
            point(at:p,now)
            return
        }
        light(nil,now)
        // The card is often lower than its list. A slow hand that passes it must not lose
        // both to a row that happens to be there. Somebody who stays wants that row.
        if isInFront(p) {
            let start = crossing ?? now
            crossing = start
            if now-start < 0.8 { waiting = nil; gone = nil; return }
        } else { crossing = nil }
        guard let target = hit(p) else {
            waiting = nil
            if list != nil || uses != nil {
                // Time to cross a gap, or to correct a corner that was cut too short.
                let start = gone ?? now
                gone = start
                if now-start < (isHeading(for:openFrames) ? 0.4 : 0.15) { return }
            }
            clear()
            // Without sidebars, the next row under the pointer starts it again.
            if layout == nil { timer?.invalidate(); timer = nil }
            return
        }
        gone = nil
        // The same card can be listed in several places.
        if let shown = candidate, shown.isSame(as:target) {
            waiting = nil
            candidate = target
            let moved = shown.rect != target.rect
            if moved, list != nil || uses != nil, let place {
                listPanel.setFrameOrigin(place.list(listPanel.frame.size,row:target.rect).origin)
            }
            if part != nil || picked != nil { closePart(); render() } else if moved { render() }
            return
        }
        if waiting.map({ !$0.hit.isSame(as:target) }) ?? true {
            // Rows that scroll past a resting pointer wait like the first one.
            if !moved { clear() }
            waiting = (target,now)
        }
        // On the way to the popups, the pointer may cut across other rows.
        let delay = candidate == nil ? 0.20 : isHeading(for:openFrames) ? 0.35 : 0.06
        if let waiting, now-waiting.since >= delay { open(target) }
    }
    private func open(_ target: Hit) {
        waiting = nil
        candidate?.owner.mark(nil)
        candidate = target
        target.owner.mark(target.place)
        context = nil
        closePart()
        showLists()
        render()
    }

    // MARK: The card and its lists

    private var place: HoverPlace? {
        candidate.map { target in
            let other = target.inSidebar ? target.mine ? opponent : deck : nil
            // The two columns of the main window open across each other, where most of the room is.
            return HoverPlace(source:target.frame,area:target.area,other:other.flatMap { $0.isVisible ? $0.frame : nil },
                              card:FaceShape.size(FaceShape.width(in:target.area),target.card),inGame:target.inSidebar,
                              prefersRight:target.inSidebar ? !target.mine : target.mine)
        }
    }
    private func render() {
        guard let candidate, let place else { return }
        // The cards for one use take the place of the hovered card.
        if part != nil, !isBeyond { face = nil; panel.orderOut(nil); return }
        let card = picked ?? candidate.card, created = picked == nil && candidate.created
        let width = FaceShape.width(in:candidate.area), hasList = list != nil || uses != nil
        var rect = place.face(FaceShape.size(width,card),row:candidate.rect,list:hasList ? listPanel.frame : nil)
        rect.origin = CGPoint(x:rect.minX.rounded(),y:rect.minY.rounded())
        // On its own it only informs. In front of a list, the pointer crosses it.
        panel.ignoresMouseEvents = !hasList
        if let face, face.card == card, face.created == created, face.rect.size == rect.size {
            panel.setFrameOrigin(SingleFace.window(rect).origin)
        } else {
            let outline = { [weak panel] in DispatchQueue.main.async { panel?.invalidateShadow() } }
            panel.show(SingleFace(card:card,width:width,created:created,changed:outline)) { _ in SingleFace.window(rect).origin }
            outline()
        }
        face = (card,created,rect)
    }
    private func current(for target: Hit) -> RelatedContext {
        RelatedContext(target.match.data,deck:target.match.deck,mine:target.mine,details:.shared)
    }
    private func showLists() {
        guard let candidate, let place else { return }
        let context = current(for:candidate)
        let found = showsRelated ? Related.shared.groups(for:candidate.card,in:context) : []
        // Most draws don't change the lists. Leave them on the page that is being read.
        let same = self.context != nil && found == groups
        self.context = context
        groups = found
        if same { return }
        let open = uses.flatMap { uses in uses.lit.map { uses.layout.rows[$0].target } }
        closePart()
        list = nil
        uses = nil
        // Slightly larger than the sidebars, because these cards are new to the player.
        // The main window has text of a fixed size.
        let scale = candidate.inSidebar ? min(1.35,max(0.92,(layout?.scale ?? 1)*1.1)) : 1
        let tallest = floor(candidate.area.height*0.82)
        // A narrow place still gets one column, even if that covers some of the rows.
        let room = CGSize(width:max(place.room,min(place.widest,250*scale)),height:tallest)
        if let model = PurposeLayout(found,height:tallest,scale:scale,details:.shared) {
            let uses = PurposeList(model)
            self.uses = uses
            listPanel.show(PurposePanel(list:uses)) { place.list($0,row:candidate.rect).origin }
            if let open, let i = model.rows.firstIndex(where: { $0.target.isSame(as:open) }) { openPart(i) }
        } else if let model = RelatedLayout(found,room:room,scale:scale,details:.shared), model.size.width <= room.width+1 {
            let list = RelatedList(model)
            self.list = list
            listPanel.show(RelatedPanel(list:list)) { place.list($0,row:candidate.rect).origin }
        } else { listPanel.orderOut(nil) }
        watchWheel()
    }
    private func openPart(_ index: Int) {
        guard let candidate, let place, let uses else { return }
        let title: String, cards: [Card]
        switch uses.layout.rows[index].target {
        case .use(let share,_): (title,cards) = (share.purpose.name,share.cards)
        case .whole(let group):
            let group = uses.layout.groups[group]
            (title,cards) = ([group.title,group.phrase].filter { !$0.isEmpty }.joined(separator:" · "),group.cards)
        case .card: return
        }
        closePart()
        let first = listPanel.frame, scale = uses.layout.scale, rect = uses.layout.rows[index].rect
        let field = place.field(beside:first,wanted:FaceLayout.width(columns:3,scale:scale))
        let list = FaceList(FaceLayout(title:"\(title) · \(cards.count) 张",cards:cards,
                                       room:CGSize(width:field.width,height:candidate.area.height-12),
                                       full:FaceShape.width(in:candidate.area),scale:scale))
        part = list
        isBeyond = field.beyond
        uses.lit = index
        let line = CGRect(x:first.minX+rect.minX,y:first.maxY-rect.maxY,width:rect.width,height:rect.height)
        partPanel.show(FacePanel(list:list)) { place.faces($0,beside:first,line:line,beyond:field.beyond).origin }
        list.prepareNext()
        watchWheel()
    }
    /// Also forgets the card that was picked from a list.
    private func closePart() {
        if part != nil { partPanel.orderOut(nil) }
        part = nil
        picked = nil
        spot = nil
        list?.lit = nil
        uses?.lit = nil
        uses?.under = nil
        watchWheel()
    }

    // MARK: Pointer inside the popups

    /// The card counts as well if there is more behind it, with all of its window. That
    /// covers the rows below it even where it is transparent.
    private var openFrames: [CGRect] {
        guard list != nil || uses != nil else { return [] }
        return [listPanel.frame]+(part != nil ? [partPanel.frame] : [])+(face != nil ? [panel.frame] : [])
    }
    /// The narrow gaps between the column and the popups count as well.
    func isInside(_ point: CGPoint) -> Bool {
        guard let candidate else { return false }
        let frames = openFrames
        return frames.contains { $0.contains(point) } ||
            !candidate.frame.contains(point) && frames.contains { $0.insetBy(dx:-HoverPlace.gap-1,dy:-2).contains(point) }
    }
    /// Between the column and the list, at the height of the list.
    private func isInFront(_ point: CGPoint) -> Bool {
        guard let candidate, list != nil || uses != nil else { return false }
        let list = listPanel.frame, column = candidate.frame
        return point.y > list.minY && point.y < list.maxY &&
            (point.x > column.maxX && point.x < list.minX || point.x > list.maxX && point.x < column.minX)
    }
    private func isHeading(for goals: [CGRect]) -> Bool {
        guard let old = trail.first?.point else { return false }
        return goals.contains { HoverPlace.heads(from:old,to:pointer,for:$0) }
    }
    /// The row that opened the lists can disappear while they are read.
    private var isAlive: Bool {
        if let window = candidate?.owner as? NSWindow { return window.isVisible }
        guard let row = candidate?.owner as? CardSpot, NSApp.isActive, row.window?.isVisible == true else { return false }
        return row.place == candidate?.place && row.card?.id == candidate?.card.id
    }
    private func spot(at point: CGPoint) -> Spot? {
        func local(_ panel: NSWindow) -> CGPoint? {
            panel.frame.contains(point) ? CGPoint(x:point.x-panel.frame.minX,y:panel.frame.maxY-point.y) : nil
        }
        if let part, let p = local(partPanel) { return part.layout.hit(p,page:part.page).map(Spot.part) }
        guard let p = local(listPanel) else { return nil }
        if let list { return list.cells.firstIndex { $0.rect.contains(p) }.map(Spot.card) }
        guard let rows = uses?.layout.rows, let i = rows.firstIndex(where: { $0.rect.contains(p) }) else { return nil }
        if case .card = rows[i].target { return .extra(i) }
        return .line(i)
    }
    private func light(_ found: Spot?, _ now: Double) {
        guard found != spot else { return }
        spot = found
        reached = now
        uses?.under = nil
        list?.lit = nil
        part?.lit = nil
        switch found {
        case .line(let i), .extra(let i): uses?.under = i
        case .card(let i): list?.lit = i
        case .part, nil: break
        }
    }
    private func point(at p: CGPoint, _ now: Double) {
        light(spot(at:p),now)
        // Someone who only crosses the lists doesn't want to open everything on the way.
        guard let spot, now-reached >= 0.10, let old = trail.first?.point, hypot(p.x-old.x,p.y-old.y) < 30 else { return }
        switch spot {
        case .line(let i):
            guard uses?.lit != i else { return }
            if part != nil, now-reached < 0.35, isHeading(for:[partPanel.frame]) { return }
            openPart(i)
            light(.line(i),now)
            render()
        case .extra(let i):
            guard uses?.lit != i, case .card(let card)? = uses?.layout.rows[i].target else { return }
            closePart()
            uses?.lit = i
            light(.extra(i),now)
            pick(card)
        case .card(let i): if let cells = list?.cells, cells.indices.contains(i) { pick(cells[i].card) }
        case .part(let i): if part?.lit != i { part?.lit = i }
        }
    }
    private func pick(_ card: Card) {
        guard picked != card else { return }
        picked = card
        render()
    }

    // MARK: Pages

    private var pages: Int { part?.layout.pages.count ?? list?.layout.pages.count ?? 1 }
    private func watchWheel() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        guard let candidate, pages > 1 else { return }
        if candidate.inSidebar, let monitor = NSEvent.addGlobalMonitorForEvents(matching:.scrollWheel,handler:{ [weak self] in self?.scroll($0) }) {
            // The game receives the event as well and has no use for it.
            monitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching:.scrollWheel,handler:{ [weak self] event in
            guard let self else { return event }
            let inside = isInside(pointer)
            // Over a row of the main window, the wheel scrolls the rows.
            if inside || self.candidate?.inSidebar == true { scroll(event) }
            return inside ? nil : event
        }) { monitors.append(monitor) }
    }
    private func scroll(_ event: NSEvent) {
        let delta = event.scrollingDeltaY
        guard event.momentumPhase.isEmpty, delta != 0, !rowsScroll(location) else { return }
        // A trackpad adds up. One slow notch of a mouse wheel reports only 0.1 lines.
        travel = event.hasPreciseScrollingDeltas ? travel+delta/24 : delta < 0 ? -1 : 1
        let now = ProcessInfo.processInfo.systemUptime
        guard abs(travel) >= 1 else { return }
        if now - turned > 0.3 { turned = now; turnPage(travel < 0 ? 1 : -1) }
        travel = 0
    }
    func turnPage(_ step: Int) {
        let old = part?.page ?? list?.page ?? 0, page = min(max(0,old+step),pages-1)
        guard page != old else { return }
        light(nil,ProcessInfo.processInfo.systemUptime)
        if let part {
            part.lit = nil
            part.page = page
            part.prepareNext()
        } else {
            list?.lit = nil
            list?.page = page
        }
    }
}
