import AppKit
import SwiftUI

private struct OpponentPanel: View {
    let layout: OpponentLayout
    let unlocked: Bool
    let opacity: Double
    private var s: CGFloat { layout.scale }
    private var f: PanelFormat { layout.format }
    private func lines(_ slots: [DeckLayout.Slot]) -> some View {
        ForEach(slots.indices, id: \.self) { i in
            let slot = slots[i]
            CardLine(card: slot.card, turn: slot.turn, created: slot.created, hint: slot.hint, scale: slot.fontScale, showHelp: false, snug: f.snug, isOut: slot.isOut)
                .frame(width: slot.rect.width, height: slot.rect.height)
                .offset(x: slot.rect.minX, y: slot.rect.minY)
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            PanelHeader(title:"对手出牌",count:"T\(layout.data.turn)",subtitle:layout.data.opponent,
                        hand:layout.data.theirHandCount,unlocked:unlocked,format:f)
            if let guess = layout.guess {
                PanelHeading(icon:"questionmark.diamond.fill",title:"奥秘 ×\(guess.count)",detail:guess.summary,format:f)
                    .offset(x:f.inset,y:f.top)
                lines(layout.secrets)
                Rectangle().fill(Ink.stroke).frame(width:f.lineWidth,height:1).offset(x:f.inset,y:layout.top-f.gap/2)
            }
            if layout.slots.isEmpty {
                Text("暂无出牌").font(.system(size: 12 * s)).foregroundStyle(Ink.dim)
                    .frame(width: layout.width, height: f.empty).offset(y: layout.top)
            }
            lines(layout.slots)
            if let note = layout.note {
                Text(note).foregroundStyle(Ink.gold).font(.system(size: 11 * s))
                    .minimumScaleFactor(0.74).lineLimit(1)
                    .frame(width:f.lineWidth,height:f.note).offset(x:f.inset, y: layout.noteY)
            }
            Text(layout.footer).font(.system(size: 10.5 * s, weight: .medium))
                .foregroundStyle(unlocked ? Ink.gold : Ink.dim)
                .frame(width:f.lineWidth,height:f.footer, alignment: .bottom)
                .overlay(alignment: .top) { Rectangle().fill(Ink.stroke).frame(height: 1) }
                .offset(x:f.inset, y: layout.footerY)
        }
        .frame(width: layout.width, height: layout.height, alignment: .topLeading)
        .imperialFrame(scale:s,opacity:opacity,unlocked:unlocked)
        .frame(width: ceil(layout.width), alignment: .leading)
        .environment(\.colorScheme, .dark)
    }
}

private final class RowMark: ObservableObject {
    @Published var rect: CGRect?
}

private struct RowOutline: View {
    @ObservedObject var mark: RowMark
    var body: some View {
        if let rect = mark.rect {
            RoundedRectangle(cornerRadius:4).strokeBorder(Ink.gold,lineWidth:1.5)
                .frame(width:rect.width,height:rect.height).offset(x:rect.minX,y:rect.minY)
        }
    }
}

private final class Floating: NSPanel, RowMarking {
    let mine: Bool
    private let marked = RowMark()
    private var spotKey: String { mine ? "deckSpot" : "enemySpot" }
    private var area: CGRect = .zero
    private var root: NSHostingView<AnyView>?
    private(set) var layout: DeckLayout?
    private(set) var opponentSlots: [DeckLayout.Slot] = []
    var skip = 0 // how far back the list of what we played is scrolled
    private var last: (match: String, played: Int) = ("",0)
    init(mine: Bool) {
        self.mine = mine
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary, .canJoinAllApplications]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
        ignoresMouseEvents = true
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown && !ignoresMouseEvents {
            let before = frame.origin
            performDrag(with:event)
            if frame.origin != before && area.width > 0 {
                UserDefaults.standard.set(PanelSpot(frame,in:area).values,forKey:spotKey)
            }
            return
        }
        super.sendEvent(event)
    }
    func mark(_ row: CGRect?) { if marked.rect != row { marked.rect = row } }
    func display(_ m: Match, area: CGRect, target: CGRect, usual: CGFloat = 0, state: AppState) {
        self.area = area
        let spot = PanelSpot(saved:UserDefaults.standard.array(forKey:spotKey) as? [Double])
        let format = PanelFormat(target,in:area,preview:state.preview,usual:usual,top:spot?.origin(width:target.width,in:area).y)
        var panel: AnyView
        if mine {
            // The next card we play shows up, wherever the list was.
            let now = (match:m.id,played:m.data.ownPlays?.count ?? 0)
            if now != last { skip = 0; last = now }
            let model = DeckLayout(m,format:format,unlocked:!state.locked,skip:skip)
            skip = model.skip
            layout = model
            panel = AnyView(DeckPanel(layout:model,opacity:state.opacity,unlocked:!state.locked,stats:state.stats,
                                      lethal:Lethal(m.data.combat,text:CardDetails.shared.text)))
        } else {
            let guess = SecretGuess(m.data.secrets,pool:Related.shared.secrets)
            let model = OpponentLayout(m,format:format,unlocked:!state.locked,guess:guess)
            opponentSlots = model.all
            panel = AnyView(OpponentPanel(layout: model, unlocked: !state.locked, opacity: state.opacity))
        }
        panel = AnyView(panel.overlay(alignment:.topLeading) { RowOutline(mark:marked) })
        let host: NSHostingView<AnyView>
        if let root { host = root; root.rootView = panel }
        else {
            host = NSHostingView(rootView: panel)
            host.sizingOptions = [.intrinsicContentSize]
            root = host
            contentView = host
        }
        ignoresMouseEvents = state.locked
        host.layoutSubtreeIfNeeded()
        let fit = host.fittingSize
        let size = NSSize(width: ceil(fit.width), height: ceil(fit.height))
        var x = target.minX
        var y = target.maxY
        if let spot {
            let corner = spot.origin(width:size.width,in:area)
            x = corner.x
            y = corner.y
        }
        x = max(area.minX + 3, min(x, area.maxX-size.width-3))
        y = min(area.maxY - 3, max(y, area.minY+size.height+3))
        setFrame(CGRect(x: round(x), y: round(y-size.height), width: size.width, height: size.height), display: true)
        if !isVisible { orderFrontRegardless() }
    }
}

final class Overlays {
    weak var dashboard: NSWindow?
    private let gameID: String
    init(gameID: String = Paths.gameID) {
        self.gameID = gameID
        hover.rowsScroll = { [weak self] in self?.scrolls(at:$0) == true }
    }
    private let left = Floating(mine: false)
    private let right = Floating(mine: true)
    private var lastArea = CGRect.zero
    private let effects = MatchEffects()
    private weak var state: AppState?
    private var monitors: [Any] = []
    private var travel: CGFloat = 0
    let hover = CardHover()
    private lazy var advice = AdviceHover { [weak self] in self?.hover.close() }
    #if UI_CHECK
    var checkAdvice: AdviceHover { advice }
    var checkPanels: [NSPanel] { [left, right] }
    var checkLayout: DeckLayout? { right.layout }
    var checkFrame: CGRect { right.frame }
    var checkArea: CGRect { lastArea }
    var checkOpponentFrame: CGRect { left.frame }
    var checkOpponentSlots: [DeckLayout.Slot] { left.opponentSlots }
    #endif

    func reset(_ state: AppState) {
        for key in ["deckSpot","enemySpot"] { UserDefaults.standard.removeObject(forKey: key) }
        fitDashboard(state)
        refresh(state)
    }
    func fitDashboard(_ state:AppState) {
        guard let dashboard, !dashboard.styleMask.contains(.fullScreen),
              let screen = dashboard.screen ?? NSScreen.main else { return }
        let target = TableLayout(in:screen.visibleFrame,zoom:state.scale).center
        if dashboard.frame != target { dashboard.setFrame(target,display:true) }
    }
    func refresh(_ state: AppState, force: Bool = true) {
        self.state = state
        hover.configure(faces:state.hoverCards,related:state.showRelated)
        if state.hoverCards, state.showRelated, let match = ([state.live].compactMap { $0 }+state.history).first(where: { $0.deck != nil }) {
            FaceSupply.prepare(for:match)
        }
        let front = NSWorkspace.shared.frontmostApplication
        let inGame = front?.bundleIdentifier == gameID || front?.bundleURL?.lastPathComponent == "Hearthstone.app"
        let showPreview = state.preview && (NSApp.isActive || inGame)
        let showLive = inGame && state.panelsOn && state.error == nil
        guard (showPreview || showLive), let m = showPreview ? state.previewMatch : state.live,
              let screen = dashboard?.screen ?? NSScreen.main else {
            effects.suspend()
            hover.stop()
            advice.stop()
            watchWheel(false)
            if left.isVisible { left.orderOut(nil); right.orderOut(nil) }
            return
        }
        var area = screen.visibleFrame
        if inGame, let pid = front?.processIdentifier, let game = gameBounds(pid: pid) {
            let visible = NSScreen.screens.max { a, b in
                let x = a.frame.intersection(game), y = b.frame.intersection(game)
                return x.width*x.height < y.width*y.height
            } ?? screen
            area = visible.visibleFrame.intersection(game)
        }
        if area.width < 550 || area.height < 320 { area = screen.visibleFrame }
        if !force && left.isVisible && right.isVisible && area == lastArea { return }
        lastArea = area
        if showPreview {
            let table = TableLayout(in:area,zoom:state.scale)
            if dashboard?.inLiveResize != true && NSEvent.pressedMouseButtons == 0 { fitDashboard(state) }
            left.display(m,area:area,target:table.left,usual:table.right.width,state:state)
            right.display(m,area:area,target:table.right,state:state)
        } else {
            let mine = TableLayout.live(in:area,zoom:state.scale,mine:true)
            left.display(m,area:area,target:TableLayout.live(in:area,zoom:state.scale,mine:false),usual:mine.width,state:state)
            right.display(m,area:area,target:mine,state:state)
        }
        if let layout = right.layout {
            if state.hoverCards {
                hover.track(layout, in: right, opponent: left, opponentSlots: left.opponentSlots, area: area)
            } else { hover.stop() }
            if showLive && !showPreview {
                effects.display(layout,frame:right.frame,area:area,animate:state.animateDraws)
            } else { effects.suspend() }
            if showLive && !showPreview && state.advisor.isShown {
                advice.display(state.advisor,layout,in:right,area:area)
            } else { advice.stop() }
            watchWheel(layout.scrollArea != nil)
        }
    }

    // MARK: Back through what we played

    private func scrolls(at point: CGPoint) -> Bool {
        let frame = right.frame
        guard right.isVisible, let area = right.layout?.scrollArea, !hover.isInside(point) else { return false }
        return area.contains(CGPoint(x:point.x-frame.minX,y:frame.maxY-point.y))
    }
    /// The sidebar lets the mouse through, so the events go to the game, which has no use for them.
    private func watchWheel(_ isOn: Bool) {
        guard isOn == monitors.isEmpty else { return }
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        travel = 0
        guard isOn else { return }
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching:.scrollWheel) { [weak self] in _ = self?.scroll($0) },
            NSEvent.addLocalMonitorForEvents(matching:.scrollWheel) { [weak self] in self?.scroll($0) == true ? nil : $0 }
        ].compactMap { $0 }
    }
    private func scroll(_ event: NSEvent) -> Bool {
        guard let state, let layout = right.layout, scrolls(at:hover.location) else { travel = 0; return false }
        let delta = event.scrollingDeltaY, page = CGFloat(layout.used.count)
        if event.phase == .began { travel = 0 }
        // One slow notch of a mouse wheel reports only 0.1 lines. A quick turn must not skip rows unseen.
        if event.hasPreciseScrollingDeltas { travel += delta/layout.used[0].rect.height }
        else if delta != 0 { travel = min(page,max(1,abs(delta).rounded())) * (delta < 0 ? -1 : 1) }
        let rows = Int(travel)
        travel -= CGFloat(rows)
        let skip = min(max(0,layout.skip-rows),layout.played-layout.used.count)
        if skip != layout.skip {
            right.skip = skip
            refresh(state)
        }
        return true
    }
    private func gameBounds(pid: pid_t) -> CGRect? {
        // Only window owner and frame metadata. No pixel capture or Accessibility access.
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let height = NSScreen.screens.first?.frame.height else { return nil }
        var best: CGRect?
        for info in windows where (info[kCGWindowOwnerPID as String] as? Int32) == pid {
            guard let raw = info[kCGWindowBounds as String] as? NSDictionary,
                  let f = CGRect(dictionaryRepresentation: raw), f.width >= 550, f.height >= 320,
                  f.width > (best?.width ?? 0) else { continue }
            best = CGRect(x: f.minX, y: height-f.maxY, width: f.width, height: f.height)
        }
        return best
    }
}
