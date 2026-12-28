import AppKit
import SwiftUI

// The check target is a separate app with its own preferences and temporary SQLite store.
func runWindowCheck(window: NSWindow, state: AppState, overlays: Overlays) {
    setbuf(stdout,nil)
    let folder = ProcessInfo.processInfo.environment["CHECK_DIR"].map { URL(fileURLWithPath:$0) }
    func verify(_ ok: Bool,_ detail: String) {
        print(ok ? "OK" : "Failed:",detail)
        if !ok { exit(2) }
    }
    func verifyLayout(_ condition:Bool,_ area:CGRect) {
        if !condition { print("Layout failed",area); exit(2) }
    }
    func save(_ w: NSWindow, _ name: String) {
        let v = w.contentView!
        if let folder, let bitmap = v.bitmapImageRepForCachingDisplay(in:v.bounds) {
            v.cacheDisplay(in:v.bounds,to:bitmap)
            try! bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
        }
    }
    @discardableResult
    func saveView<V: View>(_ view: V, _ name: String, size: CGSize? = nil) -> CGSize {
        let host = NSHostingView(rootView:view.environment(\.colorScheme,.dark))
        host.frame = CGRect(origin:.zero,size:size ?? host.fittingSize)
        // A window that is never shown gives the view the screen's resolution.
        let holder = NSWindow(contentRect:host.frame,styleMask:.borderless,backing:.buffered,defer:false)
        holder.isReleasedWhenClosed = false
        holder.contentView = host
        host.layoutSubtreeIfNeeded()
        if let folder, let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds) {
            host.cacheDisplay(in:host.bounds,to:bitmap)
            try! bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
        }
        return host.bounds.size
    }
    // Render the app's own views at their actual screen coordinates, without
    // capturing any other app, wallpaper or notifications.
    func saveTable(_ panels:[NSWindow], _ name: String = "table", alone: Bool = false) {
        guard let folder, let screen = window.screen?.visibleFrame else { return }
        let area = alone ? panels.map(\.frame).reduce(CGRect.null) { $0.union($1) }.insetBy(dx:-14,dy:-14) : screen
        let drawing = NSImage(size:area.size)
        drawing.lockFocus()
        NSColor(calibratedWhite:0.055,alpha:1).setFill()
        CGRect(origin:.zero,size:area.size).fill()
        for w in (alone ? [] : [window])+panels {
            guard let view = w.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { continue }
            view.cacheDisplay(in:view.bounds,to:bitmap)
            let rect = w.frame.offsetBy(dx:-area.minX,dy:-area.minY)
            let path = NSBezierPath(roundedRect:rect,xRadius:10,yRadius:10)
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            if w === window { NSColor(Ink.bg).setFill(); rect.fill() } // the panels are see-through
            bitmap.draw(in:CGRect(origin:rect.origin,size:view.bounds.size),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:false,hints:nil)
            NSGraphicsContext.restoreGraphicsState()
        }
        drawing.unlockFocus()
        let output = NSBitmapImageRep(data:drawing.tiffRepresentation!)!
        try! output.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
    }
    func later(_ delay: Double, _ action: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:action)
    }
    /// One after the other, each after its own pause.
    func steps(_ all: [(Double, () -> Void)]) {
        guard let first = all.first else { return }
        later(first.0) { first.1(); steps(Array(all.dropFirst())) }
    }
    func popup(_ name: String) -> NSWindow? {
        NSApp.windows.first { $0 is PopoverPanel && $0.title == name && $0.isVisible }
    }
    var face: NSWindow? { popup("卡牌详情") }
    var list: NSWindow? { popup("关联卡牌") }
    var part: NSWindow? { popup("同类卡牌") }
    /// The middle of something in a list, on screen.
    func middle(_ rect: CGRect, _ panel: NSWindow) -> CGPoint { CGPoint(x:panel.frame.minX+rect.midX,y:panel.frame.maxY-rect.midY) }
    func middle(_ rect: CGRect) -> CGPoint { CGPoint(x:rect.midX,y:rect.midY) }
    func move(_ point: CGPoint) {
        overlays.hover.testLocation = point
        overlays.hover.check()
    }
    /// Takes the pointer there in a straight line, as a hand would.
    func glide(_ goal: CGPoint, _ time: Double = 0.24, each: @escaping () -> Void = {}, then: @escaping () -> Void) {
        let start = overlays.hover.testLocation!, count = 12
        steps((1...count).map { i in (time/Double(count),{
            let part = CGFloat(i)/CGFloat(count)
            move(CGPoint(x:start.x+(goal.x-start.x)*part,y:start.y+(goal.y-start.y)*part))
            each()
        }) }+[(0,then)])
    }
    /// The card is level with its row, unless the screen ends there.
    func isLevel(_ card: CGRect, _ row: CGRect, in area: CGRect) -> Bool {
        abs(card.midY-row.midY) <= 1 || card.minY <= row.minY+1 && card.maxY >= row.maxY-1 && (area.maxY-card.maxY <= 6 || min(card.minY,list?.frame.minY ?? card.minY)-area.minY <= 6)
    }
    /// On both sides, the card stands next to its column, and right behind it what it does.
    /// Both form one block with a common edge.
    func follows(_ card: (card: Card, created: Bool, rect: CGRect), _ list: NSWindow, _ column: CGRect) -> Bool {
        let gaps = card.rect.midX > column.midX ? [card.rect.minX-column.maxX,list.frame.minX-card.rect.maxX]
            : [column.minX-card.rect.maxX,card.rect.minX-list.frame.maxX]
        return gaps.allSatisfy { abs($0-6) <= 1 } && (abs(card.rect.maxY-list.frame.maxY) <= 1 || abs(card.rect.minY-list.frame.minY) <= 1)
    }
    /// Nothing is painted around the card, and its window leaves the column free.
    func isBare(_ panel: NSWindow, _ card: CGRect) -> Bool {
        guard let view = panel.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { return false }
        view.cacheDisplay(in:view.bounds,to:bitmap)
        let k = CGFloat(bitmap.pixelsWide)/view.bounds.width, w = view.bounds.width, h = view.bounds.height
        func alpha(_ x: CGFloat, _ y: CGFloat) -> CGFloat { bitmap.colorAt(x:Int(x*k),y:Int(y*k))?.alphaComponent ?? 1 }
        return card.insetBy(dx:-6,dy:-6).contains(panel.frame) && alpha(w/2,h/2) > 0.9 &&
            [alpha(w/2,2),alpha(w/2,h-2),alpha(2,h/2),alpha(w-2,h/2),alpha(w-8,8),alpha(2,2),alpha(2,h-2),alpha(w-2,h-2)].allSatisfy { $0 < 0.05 }
    }
    /// The line of the overview that has the most cards behind it.
    func longest(_ uses: PurposeList) -> Int {
        uses.layout.rows.indices.max { a, b in
            func count(_ i: Int) -> Int { if case .use(let share,_) = uses.layout.rows[i].target { return share.cards.count }; return 0 }
            return count(a) < count(b)
        }!
    }
    func selectPage(_ page: Int, in view: NSView) {
        if let picker = view as? NSSegmentedControl, picker.segmentCount == 3 {
            picker.selectedSegment = page
            picker.sendAction(picker.action,to:picker.target)
        } else { view.subviews.forEach { selectPage(page,in:$0) } }
    }
    // Two of a mage's, after we played a minion and nothing happened.
    let secrets = [901,902].map { HiddenSecret(entityID:$0,heroClass:"MAGE",quiet:[QuietCue(cue:.minion,room:true,prey:true)]) }
    /// Both sides with a single attacker each. Nil is their turn.
    func combat(ours: Int?, of foe: Int, secrets: Int = 0, theirs: Int, of me: Int, taunt: Bool = false) -> Combat {
        func attack(_ damage: Int) -> Combat.Attack { .init(entityID:1,card:.unlisted,damage:damage,times:1) }
        func side(_ health: Int, _ secrets: Int, _ taunt: Bool) -> Combat.Side {
            .init(health:health,immune:false,shielded:false,secrets:secrets,taunt:taunt,inPlay:[])
        }
        return Combat(mine:side(me,0,taunt),theirs:side(foe,secrets,false),isOurTurn:ours != nil,threat:[attack(theirs)],
                      attacks:ours.map { [attack($0)] },isSettled:true)
    }
    /// The rows for the damage, in every state, and one picture of the whole sidebar for the four that matter most.
    func testDamage(_ game: Match, format: PanelFormat) {
        let states: [(String,Combat?,(String,String))] = [
            ("damage",combat(ours:14,of:17,theirs:11,of:26),("还差 3","")),
            ("damageLethal",combat(ours:18,of:13,theirs:11,of:26),("能斩杀","")),
            ("damageDying",combat(ours:14,of:17,theirs:22,of:22),("还差 3","会被打死")),
            ("damageTheirTurn",combat(ours:nil,of:17,theirs:11,of:26),("","")),
            ("damageSecret",combat(ours:18,of:13,secrets:1,theirs:22,of:22,taunt:true),("够了·有奥秘","有嘲讽挡着")),
            ("damageUnknown",nil,("",""))
        ]
        var match = game
        match.data.outcome = .playing
        var size: CGSize?
        for (name,combat,words) in states {
            match.data.combat = combat
            let lethal = Lethal(combat,text:CardDetails.shared.text), layout = DeckLayout(match,format:format,unlocked:false)
            func word(_ line: Lethal.Line?, _ isOurs: Bool) -> String { line.map { DamageRows.verdict($0.note,isOurs:isOurs).text } ?? "" }
            verify((word(lethal.ours,true),word(lethal.theirs,false)) == words,"damage rows: "+name)
            let drawn = saveView(DeckPanel(layout:layout,opacity:0.94,unlocked:false,stats:state.stats,lethal:lethal),name)
            verify(drawn == size ?? drawn && drawn.width == format.width,"the same size whatever they say")
            size = drawn
        }
        // Every text fits at its normal size, up to two digits.
        func width(_ text: String, _ weight: NSFont.Weight) -> CGFloat {
            (text as NSString).size(withAttributes:[.font:NSFont.monospacedDigitSystemFont(ofSize:11.5,weight:weight)]).width
        }
        let rest = format.lineWidth/format.scale-DamageRows.title-DamageRows.sum-5
        let notes: [Lethal.Note] = [.short(88),.enough,.secret,.taunt,.unsure,.none]
        verify(width("对面打你",.medium) <= DamageRows.title && width("至少 88 ／ 88 血",.bold) <= DamageRows.sum &&
               notes.allSatisfy { note in [true,false].allSatisfy { width(DamageRows.verdict(note,isOurs:$0).text,.bold) <= rest } },"damage rows need no smaller type")
    }
    func testExternal(_ original: Match, panels: [NSWindow]) {
        state.endPreview()
        verify(panels.allSatisfy { !$0.isVisible },"preview dismissed")
        var match = original
        match.time = Date()
        match.data.outcome = .playing
        match.data.remaining = match.deck!.cards
        match.data.trackedDraws = []
        match.data.myDeckCount = match.data.remaining.values.reduce(0,+)
        let cards = match.data.sortedRemaining.map(\.0)
        let last = cards.first(where:{ match.data.remaining[$0] == 1 }) ?? cards[0]
        let pair = cards.first(where:{ match.data.remaining[$0] == 2 }) ?? cards[1]
        let sequence = [last,pair].enumerated().map { Draw(card:$0.element,turn:1,entityID:$0.offset+20) }
        // A deck of many different cards fills the panel, which then keeps its height.
        let few = Set(cards.prefix(10)+[last,pair])
        match.data.remaining = match.data.remaining.filter { few.contains($0.key) }
        let now = Calendar.current.dateComponents([.hour,.minute,.second],from:.now)
        match.data.clock = TurnClock(mine:true,start:Double(now.hour!*3600+now.minute!*60+now.second!),length:75)
        match.data.secrets = secrets
        match.data.combat = combat(ours:14,of:17,theirs:11,of:26)
        // Enough to ask about, and advice that only plays the card in hand.
        let person = Position.Side(health:26,marks:[],attack:0,isReady:false,nextMana:6,powers:[],weapon:nil,board:[],secrets:[],effects:[])
        let held = Position.Held(entityID:1,card:cards[0],kind:"SPELL",cost:cards[0].cost,price:0,attack:0,health:0,spellDamage:0,isLocked:false,lock:nil,counter:0,effects:[])
        match.data.position = Position(turn:match.data.turn,isAhead:false,mine:person,theirs:person,hand:[held],mana:5,spellDamage:0,corpses:0,isFirstMinionCheaper:false,hasActed:false)
        state.live = match
        // Stand in for a panel that the user dragged away from its default place.
        UserDefaults.standard.set([1.0,0.12],forKey:"deckSpot")
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath:CommandLine.arguments[1])
        try! helper.run()
        let pid = helper.processIdentifier, asked = Date()
        // The system may look into a freshly built app for seconds before it opens. Its own
        // timetable starts when it comes to the front, so this one does too.
        Timer.scheduledTimer(withTimeInterval:0.05,repeats:true) { timer in
            let front = NSWorkspace.shared.frontmostApplication
            let waited = Date().timeIntervalSince(asked)
            guard front?.processIdentifier == pid || waited > 12 else { return }
            timer.invalidate()
            print("Stand-in game",front?.localizedName ?? "-","in front after",(waited*10).rounded()/10,"s, still running",helper.isRunning)
            verify(front?.processIdentifier == pid,"the stand-in game opens")
            followExternal(match,panels:panels,helper:helper,last:last,pair:pair,sequence:sequence)
        }
    }
    func followExternal(_ opened: Match, panels: [NSWindow], helper: Process, last: Card, pair: Card, sequence: [Draw]) {
        var match = opened
        let pid = helper.processIdentifier
        /// The countdown as it is drawn at this moment.
        func countdown() -> Data? {
            guard let view = panels[1].contentView, let layout = overlays.checkLayout,
                  let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { return nil }
            view.cacheDisplay(in:view.bounds,to:bitmap)
            let scale = CGFloat(bitmap.pixelsWide)/view.bounds.width
            let row = CGRect(x:0,y:layout.clockY*scale,width:CGFloat(bitmap.pixelsWide),height:layout.format.timer*scale)
            return bitmap.cgImage?.cropping(to:row).flatMap { NSBitmapImageRep(cgImage:$0).representation(using:.png,properties:[:]) }
        }
        var asked: [Question] = [], reply: ((Result<Data, AskFailure>) -> Void)?
        let advice = overlays.checkAdvice
        var button: NSWindow? { popup("AI 分析") }
        func isInFront() -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
        /// Whoever would get a click there.
        func owner(_ x: CGFloat, _ y: CGFloat) -> Int { NSWindow.windowNumber(at:CGPoint(x:x,y:y),belowWindowWithWindowNumber:0) }
        /// The sidebar without the countdown, which runs on.
        func sidebar() -> [Data?] {
            guard let view = panels[1].contentView, let layout = overlays.checkLayout, let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { return [] }
            view.cacheDisplay(in:view.bounds,to:bitmap)
            let scale = CGFloat(bitmap.pixelsWide)/view.bounds.width, w = CGFloat(bitmap.pixelsWide), h = CGFloat(bitmap.pixelsHigh)
            let from = layout.clockY*scale, to = (layout.clockY+layout.format.timer)*scale
            return [CGRect(x:0,y:0,width:w,height:from),CGRect(x:0,y:to,width:w,height:h-to)].map { rect in
                bitmap.cgImage?.cropping(to:rect).flatMap { NSBitmapImageRep(cgImage:$0).representation(using:.png,properties:[:]) }
            }
        }
        let begin = Date()
        later(1.4) {
            verify(button == nil && !state.advisor.canAsk,"without the setting, there is no button")
            state.advisor.ask = { question, done in asked.append(question); reply = done; return {} }
            advice.testLocation = .zero
            let before = overlays.checkFrame, drawn = sidebar()
            state.adviceOn = true
            guard let button else { verify(false,"the button in our turn"); return }
            let row = CGRect(x:before.minX,y:before.maxY-overlays.checkLayout!.clockY-overlays.checkLayout!.format.timer,width:before.width,height:overlays.checkLayout!.format.timer)
            verify(row.contains(button.frame) && overlays.checkFrame == before && drawn.count == 2 && sidebar() == drawn,"the sidebar stays as it was, down to the pixel")
            // The system knows a new window only once this step is over and it has been drawn.
            let shown = Date()
            func press() {
                guard owner(button.frame.midX,button.frame.midY) != button.windowNumber, Date().timeIntervalSince(shown) < 0.5 else { return click() }
                later(0.02,press)
            }
            press()
        }
        func click() {
            guard let button else { verify(false,"the button in our turn"); return }
            let ours = Set(NSApp.windows.map(\.windowNumber))
            verify(owner(button.frame.midX,button.frame.midY) == button.windowNumber && !ours.contains(owner(button.frame.minX-8,button.frame.midY)) &&
                   !ours.contains(owner(button.frame.midX,button.frame.minY-20)) && panels.allSatisfy(\.ignoresMouseEvents),"only the button takes clicks, everything else goes to the game")
            verify(asked.isEmpty,"nobody is asked before a click")
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                button.sendEvent(NSEvent.mouseEvent(with:type,location:CGPoint(x:button.frame.width/2,y:button.frame.height/2),modifierFlags:[],timestamp:0,
                                                    windowNumber:button.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!)
            }
            verify(asked.count == 1 && isInFront() && !NSApp.isActive,"a click asks once, and the game keeps the focus")
            save(button,"adviceWaiting")
            let step: [String: Any] = ["action":"出牌","card":match.data.position!.hand[0].card.name,"target":"无","cost":2,"effect":"测试用的一步"]
            reply?(.success(try! JSONSerialization.data(withJSONObject:["steps":[step],"total_cost":2,"result":"","next_turn":"测试","watch_out":"测试"] as [String: Any])))
            verify(popup("AI 建议") == nil,"the advice waits for the pointer")
            advice.testLocation = CGPoint(x:button.frame.midX,y:button.frame.midY)
            later(0.35,read)
        }
        // The stand-in game goes to full screen about now. If the free area changes, the button moves with the sidebar.
        func read() {
            guard let button else { verify(false,"the advice beside the sidebar"); return }
            let place = CGPoint(x:button.frame.midX,y:button.frame.midY)
            guard let shown = popup("AI 建议"), place == advice.testLocation else {
                print("No advice yet, button",button.frame,"pointer",advice.testLocation ?? .zero,"area",overlays.checkArea)
                advice.testLocation = place
                if Date().timeIntervalSince(begin) < 3.4 { later(0.2,read) } else { verify(false,"the advice beside the sidebar") }
                return
            }
            verify(overlays.checkArea.contains(shown.frame) && shown.frame.maxX < overlays.checkFrame.minX && shown.ignoresMouseEvents && face == nil && isInFront(),"the advice beside the sidebar")
            save(button,"adviceReady")
            save(shown,"advice")
            advice.testLocation = .zero
        }
        later(3.92) {
            let screen = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
            verify(popup("AI 建议") == nil && button?.isOnActiveSpace == true && screen.contains { $0[kCGWindowNumber as String] as? Int == button?.windowNumber } && isInFront(),"the button above a full screen game")
            // Between two turns, there may be no position for some seconds. The button stays all the same.
            let place = button?.frame
            var pause = match
            (pause.data.clock,pause.data.position) = (nil,nil)
            state.live = pause
            state.refresh?()
            verify(place != nil && button?.frame == place && !state.advisor.canAsk && state.advisor.state.advice != nil && asked.count == 1,"the button stays between two turns")
            // The cards that were drawn meanwhile don't matter. The opponent's turn does, but the advice stays.
            let position = match.data.position!
            match.data.clock = TurnClock(mine:false,start:match.data.clock!.start+30,length:75)
            match.data.position = Position(turn:position.turn+1,isAhead:true,mine:position.mine,theirs:position.theirs,hand:position.hand,mana:6,spellDamage:0,corpses:0,isFirstMinionCheaper:false,hasActed:false)
            state.live = match
            state.refresh?()
            guard let button, case .left = state.advisor.state else { verify(false,"the button in the opponent's turn"); return }
            verify(overlays.checkFrame.contains(button.frame) && state.advisor.isAhead && asked.count == 1,"the button in the opponent's turn")
            save(button,"adviceAgain")
            advice.testLocation = CGPoint(x:button.frame.midX,y:button.frame.midY)
            later(0.25) {
                guard let shown = popup("AI 建议") else { verify(false,"the old advice can still be read"); return }
                verify(overlays.checkArea.contains(shown.frame) && asked.count == 1 && isInFront(),"the old advice can still be read")
                save(shown,"adviceOld")
                // The other setting: our next turn begins, and nobody clicks.
                advice.testLocation = .zero
                state.adviceByClick = false
                let now = Calendar.current.dateComponents([.hour,.minute,.second],from:Date())
                match.data.clock = TurnClock(mine:true,start:Double(now.hour!*3600+now.minute!*60+now.second!),length:75)
                match.data.position = position
                state.live = match
                state.refresh?()
                verify(asked.count == 1,"it waits until the log is complete")
                later(0.8) {
                    guard let button = popup("AI 分析"), case .waiting = state.advisor.state else { verify(false,"asked by itself as our turn began"); return }
                    verify(asked.count == 2 && isInFront() && !NSApp.isActive && popup("AI 建议") == nil,"asked by itself as our turn began, and nothing opens")
                    save(button,"adviceBySelf")
                    state.adviceOn = false
                    verify(popup("AI 分析") == nil && popup("AI 建议") == nil && state.advisor.state == .idle,"switched off, nothing is left of it")
                    state.adviceByClick = true
                }
            }
        }
        var counted: Data?
        later(1.3) {
            save(panels[0],"liveOpponent")
            save(panels[1],"liveMine")
            let rows = overlays.checkOpponentSlots, guess = SecretGuess(match.data.secrets,pool:Related.shared.secrets)!
            verify(guess.all.count == 6 && rows.prefix(6).map(\.card) == guess.all.map(\.card) && rows.prefix(6).map(\.hint) == guess.all.map(\.hint) &&
                   rows.filter(\.isOut).map(\.card.name) == ["爆炸符文"] && guess.rows.count == 5 &&
                   rows.count > 6 && rows.dropFirst(6).allSatisfy { $0.hint == nil },"what the secrets can be stands above the opponent's plays")
            counted = countdown()
            verify(counted != nil,"countdown")
        }
        later(2.55) { verify(countdown() != counted,"the countdown runs by itself behind another app") }
        for (i,when) in [1.25,3.9].enumerated() {
            later(when) {
                let screen = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements], kCGNullWindowID) as? [[String:Any]] ?? []
                let ids = screen.compactMap { $0[kCGWindowNumber as String] as? Int }
                let front = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
                let active = panels.allSatisfy { $0.isOnActiveSpace && $0.isVisible && $0.ignoresMouseEvents && ids.contains($0.windowNumber) }
                if !front || !active {
                    print("Surface active",front,"helper alive",helper.isRunning,"live",state.live != nil,
                          "auto",state.panelsOn,"error",state.error ?? "-",
                          "visible, same Space, mouse passthrough, onscreen",
                          panels.map { [$0.isVisible,$0.isOnActiveSpace,$0.ignoresMouseEvents,ids.contains($0.windowNumber)] })
                }
                verify(front && active,i==0 ? "external window and focus":"external full screen and focus")
                if i == 0 {
                    verify(popup("套牌识别") != nil,"automatic deck banner")
                    save(popup("套牌识别")!,"banner")
                } else {
                    verify(popup("套牌识别") == nil,"automatic banner faded")
                }
            }
        }
        var start = CGRect.zero
        later(2.85) {
            // The stand-in game may be entering full screen at this moment. Catch up
            // first, so that only the card count changes between the two frames.
            let earlier = overlays.checkArea
            // What we played fills the sidebar to the bottom, so its height only changes without that.
            match.data.hand = []
            match.data.ownPlays = []
            state.live = match
            state.refresh?()
            let area = overlays.checkArea
            if area != earlier { print("Game area moved before measuring",earlier,area) }
            let layout = overlays.checkLayout!
            start = layout.screenFrame(layout.source(last)!,in:overlays.checkFrame)
            match.data.remaining[last] = nil
            match.data.remaining[pair] = 1
            match.data.trackedDraws = sequence
            match.data.myDeckCount -= 2
            state.live = match
            let before = overlays.checkFrame
            state.refresh?()
            let after = overlays.checkFrame
            if area != overlays.checkArea { print("Game area moved while measuring",area,overlays.checkArea) }
            verify(before.height != after.height && before.maxY == after.maxY && before.maxX == after.maxX,"dragged panel keeps its top edge")
            if let p = popup("抽牌") {
                save(p,"motion")
                verify(abs(p.frame.midY-start.midY) <= 2,"last copy departs from original row")
            } else { verify(false,"missing outgoing card") }
        }
        later(3.19) {
            guard let p = popup("抽牌") else { verify(false,"animation missing");return }
            print("Motion",start.minX,p.frame.minX,p.alphaValue)
            verify(p.frame.minX < start.minX && p.alphaValue < 1 && p.alphaValue > 0,"slide left while fading")
        }
        later(3.82) {
            verify(popup("抽牌") != nil,"second draw queued")
            state.refresh?()
        }
        later(7.1) {
            UserDefaults.standard.removeObject(forKey:"deckSpot")
            verify(panels.allSatisfy { !$0.isVisible } && popup("抽牌") == nil,"hidden after leaving game")
            NSApp.terminate(nil)
        }
    }

    // Never the real one, whatever a step switches on or an interrupted run has left on
    state.advisor.ask = { _,_ in verify(false,"asked before the test was ready"); return {} }
    var attempts = 0
    Timer.scheduledTimer(withTimeInterval:0.35,repeats:true) { timer in
        attempts += 1
        if attempts > 42 {
            print("Failed: gave up waiting. Reading logs",state.busy,"app active",NSApp.isActive,"window key",window.isKeyWindow,
                  "front",NSWorkspace.shared.frontmostApplication?.localizedName ?? "-")
            exit(1)
        }
        guard !state.busy && attempts >= 3 else { return }
        // Match the real precondition for pressing Preview. A heavily loaded
        // desktop can deliver activation after history is already populated.
        guard NSApp.isActive && window.isKeyWindow else {
            if attempts == 3 { print("Waiting for the check window to become active") }
            return
        }
        timer.invalidate()
        // An interrupted run leaves its settings behind.
        UserDefaults.standard.removeObject(forKey:"deckSpot")
        (state.hoverCards,state.showRelated,state.panelsOn,state.animateDraws,state.scale,state.adviceOn,state.adviceByClick) = (true,true,true,true,1,false,true)
        verify(state.error == nil,"loaded history: \(state.history.count)")
        save(window,"home")
        if let table = Bundle.main.url(forResource:"cards",withExtension:"tsv"),let catalog = try? Catalog(url:table) {
            let examples:[(String,CardRarity?)] = [
                ("BE_349",.common), ("TLC_464",.rare), ("JAIL_987",.epic), ("JAIL_800",.legendary),
                ("GAME_005",nil), ("CS2_029",nil), ("CORE_CS2_029",.common)
            ]
            verify(examples.allSatisfy { id, rank in
                guard let card = catalog.card(id:id) else { return false }
                return card.rarity == rank && (rank.map { card.helpText.contains($0.label) } ?? true)
            }, "bundled rarity data, hover label, reprints and unranked cards")
        } else { verify(false, "missing catalog") }
        /// Not every match has cards with a long and with a short list, one of them in our hand, which the pointer goes to later.
        func hasLists(_ match: Match) -> Bool {
            let area = NSScreen.main!.frame, format = PanelFormat(TableLayout.live(in:area,zoom:1,mine:true),in:area,preview:false)
            let layout = DeckLayout(match,format:format,unlocked:false), context = RelatedContext(match.data,deck:match.deck,mine:true,details:.shared)
            let lists = (layout.deck+layout.hand+layout.used).map { Related.shared.groups(for:$0.card,in:context) }
            guard let long = lists.firstIndex(where:{ $0.contains(where:\.isLong) }) else { return false }
            // The main window lists what we drew, the newest first. About eight of them fit without scrolling.
            let drawn = (match.data.draws.reversed().map(\.card)+(match.data.opening ?? [])).prefix(8).map { Related.shared.groups(for:$0,in:context) }
            guard drawn.contains(where:{ $0.contains(where:\.isLong) }), drawn.contains(where:{ !$0.isEmpty && !$0.contains(where:\.isLong) }) else { return false }
            return long+1 < layout.deck.count && lists.contains { !$0.isEmpty && !$0.contains(where:\.isLong) } &&
                lists[layout.deck.count..<(layout.deck.count+layout.hand.count)].contains { !$0.isEmpty }
        }
        func fits(_ match: Match) -> Bool {
            match.isComplete && match.deck != nil && match.data.draws.count >= 3 && (match.data.ownPlays?.count ?? 0) >= 3 && !match.data.plays.isEmpty && hasLists(match)
        }
        // The game deletes its older logs after a few starts, and not every evening has a match that was cut off.
        if let table = Bundle.main.url(forResource:"cards",withExtension:"tsv") {
            let backup = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/炉边记牌-测试日志")
            if let update = try? Reader(cards:table,logs:backup,folder:Paths.support).poll(launch:nil) { state.apply(update) }
            print("Games with those of the backup:",state.history.count)
        }
        guard let game = state.history.first(where:fits) else { print("Failed: no complete game for the window test");exit(1) }
        print("Game", state.history.firstIndex { $0.id == game.id }!+1, "of", state.history.count, "from", game.time)
        let owned = Set(game.deck!.cards.keys.map(\.name))
        let held = Array(Related.shared.pool.filter { !owned.contains($0.name) }.prefix(10))
        verify(held.count == 10,"cards for a full hand")
        let guess = SecretGuess(secrets,pool:Related.shared.secrets)!
        let sizes = [(800,540),(1024,690),(1280,720),(1440,810),(1512,900),(1710,993),(1920,1080),(2560,1440),(1080,1920)]
        for (width,height) in sizes {
            let area = CGRect(x:-width,y:45,width:width,height:height)
            for zoom in [AppState.scales.lowerBound,1,1.2,AppState.scales.upperBound].map({ CGFloat($0) }) {
                let grid = TableLayout(in:area,zoom:zoom)
                let frames = [grid.left,grid.center,grid.right]
                verifyLayout(frames.allSatisfy { area.contains($0) && $0.maxY == grid.center.maxY } &&
                    grid.left.width <= grid.right.width && grid.left.width >= min(150,grid.right.width) && grid.center.width >= 360 &&
                    grid.left.maxX < grid.center.minX && grid.center.maxX < grid.right.minX &&
                    grid.center.minX-grid.left.maxX == grid.right.minX-grid.center.maxX,area)
                for preview in [false,true] {
                    let pane = preview ? grid.right : TableLayout.live(in:area,zoom:zoom,mine:true)
                    let spec = PanelFormat(pane,in:area,preview:preview)
                    var opening = game
                    opening.data.remaining = game.deck!.cards
                    (opening.data.hand,opening.data.ownPlays) = ([],[])
                    (opening.data.warning,opening.data.unknown) = (nil,0) // neither is there yet
                    let deck = DeckLayout(opening,format:spec,unlocked:false)
                    // The left sidebar may have to be narrower.
                    let side = preview ? grid.left : TableLayout.live(in:area,zoom:zoom,mine:false)
                    let theirs = PanelFormat(side,in:area,preview:preview,usual:pane.width)
                    let opponent = OpponentLayout(opening,format:theirs,unlocked:false)
                    verifyLayout(area.contains(side) && opponent.width == side.width && opponent.all.allSatisfy { $0.rect.maxX <= side.width },area)
                    // At the default size both sidebars stay out of the way of the board.
                    // Only small windows, where names need a minimum width, take a larger share.
                    if zoom == 1 {
                        verifyLayout(pane.width <= max(180,area.width*0.13) && pane.height <= area.height*0.63,area)
                        // The two rows for the damage come on top of what the sidebar took before.
                        verifyLayout(preview || deck.height-(deck.top-deck.damageY) <= area.height*(height < 600 ? 0.80 : 0.70),area)
                    }
                    verifyLayout(area.contains(pane) && deck.height <= spec.limit && opponent.height <= pane.height &&
                        deck.deck.count == game.deck!.cards.count && deck.deck.allSatisfy {
                            $0.rect.maxX <= deck.width && $0.rect.maxY <= deck.height && $0.rect.height > 0 &&
                            deck.hit(CGPoint(x:$0.rect.midX,y:$0.rect.midY))?.card == $0.card
                        },area)
                    // What the secrets can be, and below it at least the latest play.
                    let guarded = OpponentLayout(opening,format:theirs,unlocked:false,guess:guess), lines = guarded.all
                    verifyLayout(guarded.height <= pane.height && !guarded.secrets.isEmpty && guarded.slots.first?.card == opponent.slots.first?.card &&
                        zip(lines,lines.dropFirst()).allSatisfy { $0.rect.maxY <= $1.rect.minY+0.01 } &&
                        lines.allSatisfy { $0.rect.minY >= theirs.top && $0.rect.maxY <= guarded.footerY+0.01 && $0.rect.maxX <= guarded.width },area)
                    if zoom == 1 && height >= 690 { verifyLayout(guarded.secrets.map(\.card) == guess.all.map(\.card) && guarded.secrets.map(\.isOut) == guess.all.map(\.isOut) && guarded.slots.count >= min(3,opening.data.plays.count),area) }
                    // The record and the clock have their own place between the title and the cards.
                    verifyLayout(deck.recordY >= spec.top && deck.clockY >= deck.recordY+2*spec.record && deck.damageY >= deck.clockY+spec.timer &&
                        deck.deck[0].rect.minY >= deck.damageY+2*spec.damage,area)
                    // Three cards in hand, then ten, on top of the whole deck. Later on, what we played as well.
                    for (n,cards,plays) in [(3,opening.data.remaining,0),(10,opening.data.remaining,2),(4,game.data.remaining,30),(10,game.data.remaining,30),(5,[:],30)] {
                        var later = opening
                        later.data.remaining = cards
                        later.data.hand = Array(held.prefix(n))
                        later.data.ownPlays = (0..<plays).map { SeenPlay(card:held[$0%10],turn:1+$0/3) }
                        let full = DeckLayout(later,format:spec,unlocked:false)
                        let rows = full.deck + full.hand + full.used
                        verifyLayout(full.height <= spec.limit && full.height <= max(spec.height+2*spec.damage+4*spec.scale,deck.height,spec.depth)+1 &&
                            full.deck.map(\.card) == later.data.sortedRemaining.map(\.0) && zip(rows,rows.dropFirst()).allSatisfy { $0.rect.maxY <= $1.rect.minY+0.01 } &&
                            rows.allSatisfy { $0.rect.maxY <= full.height && full.hit(CGPoint(x:$0.rect.midX,y:$0.rect.midY))?.rect == $0.rect },area)
                        verifyLayout(full.hand.map(\.card) == Array(held.prefix(full.hand.count)),area)
                        verifyLayout(full.used.map(\.card) == later.data.ownPlays!.suffix(full.used.count).reversed().map(\.card) &&
                            Set(rows.map(\.rect.height)).count == 1 && Set(rows.map(\.fontScale)).count == 1 &&
                            (full.used.isEmpty || full.hand.count == n),area)
                        // The wheel is only for what doesn't fit above the edge of the screen, and nothing gets smaller type before that.
                        let line = rows.first?.rect.height ?? 0
                        verifyLayout(full.used.count == plays || full.height+line > spec.depth-1 || full.height+line > spec.limit-1,area)
                        verifyLayout(rows.isEmpty || line >= 26*spec.scale-0.01 || full.height > spec.depth-line-1,area)
                        if !preview { verifyLayout(full.height <= max(spec.height+2*spec.damage+4*spec.scale,deck.height)+1 || pane.maxY-full.height >= area.minY+area.height*0.05,area) }
                        // Going back through them moves nothing, and reaches the first one.
                        for back in [1,5,99] {
                            let past = DeckLayout(later,format:spec,unlocked:false,skip:back), left = min(back,max(0,plays-full.used.count))
                            verifyLayout(past.height == full.height && (past.deck+past.hand+past.used).map(\.rect) == rows.map(\.rect) &&
                                (past.deck+past.hand).map(\.card) == (full.deck+full.hand).map(\.card) && past.skip == left && past.scrollArea == full.scrollArea &&
                                past.used.map(\.turn) == later.data.ownPlays!.dropLast(left).suffix(full.used.count).reversed().map(\.turn) &&
                                past.used.map(\.card) == later.data.ownPlays!.dropLast(left).suffix(full.used.count).reversed().map(\.card),area)
                        }
                        verifyLayout((full.scrollArea == nil) == (full.used.isEmpty || full.used.count == plays),area)
                        if zoom == 1 && height >= 900 { verifyLayout(full.hand.count >= min(n,3),area) }
                        // With an ordinary hand, what we played last shows as well.
                        if zoom == 1 && height >= 990 { verifyLayout(full.used.count >= (n > 5 || plays == 0 ? 0 : cards.isEmpty ? 3 : 1),area) }
                    }
                }
                // Every row stays inside, wherever the sidebar was dropped, and the third card played hides nothing.
                for drop in [0,0.1,0.2,0.35] {
                    let pane = TableLayout.live(in:area,zoom:zoom,mine:true)
                    let spec = PanelFormat(pane,in:area,preview:false,top:min(pane.maxY,area.maxY-drop*area.height))
                    for singles in [0,12,22,30] { for hand in [0,1,5,10] {
                        var later = game, before = 0
                        later.data.remaining = Dictionary(uniqueKeysWithValues:Related.shared.pool.suffix(singles).map { ($0,1) })
                        later.data.hand = Array(held.prefix(hand))
                        for plays in [0,1,2,3,4,8,30] {
                            later.data.ownPlays = (0..<plays).map { SeenPlay(card:held[$0%10],turn:1+$0/3) }
                            let full = DeckLayout(later,format:spec,unlocked:false), rows = full.deck + full.hand + full.used
                            let foot = full.footer == nil ? 0 : spec.footer
                            verifyLayout(full.deck.count == singles && rows.allSatisfy { $0.rect.maxY <= full.height-spec.inset-foot+1 } &&
                                zip(rows,rows.dropFirst()).allSatisfy { $0.rect.maxY <= $1.rect.minY+0.01 } && full.used.count >= min(before,3),area)
                            before = full.used.count
                        }
                    } }
                }
                // A dropped panel keeps its top edge however many cards are left.
                let dropped = CGRect(x:area.maxX-220,y:area.midY-100,width:200,height:300)
                let spot = PanelSpot(saved:PanelSpot(dropped,in:area).values)!
                let corner = spot.origin(width:200,in:area)
                verifyLayout(abs(corner.x-dropped.minX) < 0.01 && abs(corner.y-dropped.maxY) < 0.01,area)
            }
        }
        // Lists of related cards, from a single token to several pages.
        let table = try! Catalog(url:Bundle.main.url(forResource:"cards",withExtension:"tsv")!)
        for (id,mine) in [("TLC_464",true),("CORE_GIL_836",true),("JAIL_987",true),("CATA_561",true),("TIME_014",true),("FIR_900",false)] {
            guard let card = table.card(id:id) else { verify(false,"missing "+id); return }
            var data = game.data
            if !mine { data.opponentClass = "DEATHKNIGHT" }
            let groups = Related.shared.groups(for:card,in:RelatedContext(data,deck:game.deck,mine:mine,details:.shared))
            verify(!groups.isEmpty,"related cards for "+card.name)
            for (width,height) in [(420.0,540.0),(700,640),(1040,880),(1500,1100)] {
                for scale in [0.92,1.35] {
                    let room = CGSize(width:width,height:height)
                    guard let model = RelatedLayout(groups,room:room,scale:scale,details:.shared) else { verify(false,"no layout"); return }
                    let bounds = CGRect(origin:.zero,size:model.size)
                    verifyLayout(model.size.width <= width && model.size.height <= height+1,bounds)
                    // Every card once per section, inside the panel and clear of the others.
                    verifyLayout(model.pages.flatMap { $0.cells.map(\.card) } == groups.flatMap { $0.sections.flatMap(\.cards) },bounds)
                    for page in model.pages {
                        let rects = page.cells.map(\.rect) + page.labels.map(\.rect)
                        verifyLayout(!page.cells.isEmpty && rects.allSatisfy { bounds.contains($0) && $0.maxY <= bounds.maxY-model.footer },bounds)
                        for (i,a) in rects.enumerated() { for b in rects[..<i] { verifyLayout(!a.insetBy(dx:0,dy:0.5).intersects(b.insetBy(dx:0,dy:0.5)),bounds) } }
                    }
                }
            }
        }
        // Overviews: one list, one by type, two lists, two that are only summoned, and one with a few cards below it.
        for id in ["CORE_GIL_836","TLC_464","Core_LOE_115","JAIL_507","FIR_920"] {
            guard let card = table.card(id:id) else { verify(false,"missing "+id); return }
            let groups = Related.shared.groups(for:card,in:RelatedContext(game.data,deck:game.deck,mine:true,details:.shared))
            for (height,scale) in [(768.0,0.92),(1073,0.923),(1440,1.35)] {
                guard let model = PurposeLayout(groups,height:height*0.82,scale:scale,details:.shared) else { verify(false,"no overview for "+card.name); return }
                let bounds = CGRect(origin:.zero,size:model.size), rects = model.rows.map(\.rect)+model.labels.map(\.rect)
                verifyLayout(model.size.height <= height && rects.allSatisfy { bounds.contains($0) },bounds)
                for (i,a) in rects.enumerated() { for b in rects[..<i] { verifyLayout(!a.insetBy(dx:0,dy:0.5).intersects(b.insetBy(dx:0,dy:0.5)),bounds) } }
            }
        }
        // A deck holding cards that came out after the bundled table.
        var early = game
        let fresh = game.deck!.cards.keys.sorted { $0.dbfId > $1.dbfId }.prefix(3)
        var listed = game.deck!.cards
        listed[.unlisted] = fresh.reduce(0) { $0 + listed.removeValue(forKey:$1)! }
        early.deck = Deck(name:game.title,code:"",cards:listed)
        early.data.remaining = listed
        early.data.warning = nil
        early.data.unknown = 0
        let screen = CGRect(x:0,y:0,width:1710,height:1073)
        let slim = PanelFormat(TableLayout.live(in:screen,zoom:1,mine:true),in:screen,preview:false)
        let unlisted = DeckLayout(early,format:slim,unlocked:false)
        verify(unlisted.deck.last?.card == .unlisted && unlisted.note?.contains("新卡未收录") == true && Card.unlisted.helpText.contains("更新"),
               "unlisted cards stay visible below the known ones")
        saveView(DeckPanel(layout:unlisted,opacity:0.94,unlocked:false,stats:state.stats,lethal:.opening),"unlisted")
        testDamage(game,format:slim)
        // Everything in our hand is listed, also with copies left in the deck, and equal cards share a row.
        var some = game
        let kept = game.data.sortedRemaining[0].0
        some.data.hand = [held[0],kept,held[1],held[0]]
        let own = DeckLayout(some,format:slim,unlocked:false)
        verify(own.hand.map(\.card) == [held[0],kept,held[1]] && own.hand.map(\.count) == [2,1,1] && own.deck.contains { $0.card == kept },"all cards in hand")
        some.data.hand = nil
        some.data.ownPlays = nil
        let older = DeckLayout(some,format:slim,unlocked:false)
        verify(older.hand.isEmpty && older.used.isEmpty && older.deck.map(\.card) == own.deck.map(\.card),"a match saved before both were recorded")
        let made = OpponentLayout(game,format:slim,unlocked:false).slots
        verify(made.map(\.created) == game.data.plays.suffix(made.count).reversed().map { $0.created == true } &&
               made.contains(where:\.created) && !made.allSatisfy(\.created),"generated cards marked in the opponent panel")
        verify(state.cardSource?.tag == CardData.Package(Bundle.main.resourceURL!)?.source.tag,"card data source")
        for (isOn,byClick,name) in [(false,false,"settingsOff"),(true,true,"settingsClick"),(true,false,"settings")] {
            (state.adviceOn,state.adviceByClick) = (isOn,byClick)
            let sheet = saveView(Preferences(app:state),name)
            verify(sheet.height <= window.contentView!.bounds.height,"settings fit the window \(sheet)")
        }
        state.panelsOn = false
        verify(!state.advisor.isAutomatic,"with hidden panels, it doesn't ask by itself")
        state.panelsOn = true
        verify(state.advisor.isAutomatic,"and does again once they are back")
        (state.adviceOn,state.adviceByClick) = (false,true)
        verify(!state.advisor.isAutomatic,"only clicks")
        let ended = state.history.filter { $0.isRanked && $0.isComplete }
        verify(state.stats.total.games == ended.count && state.stats.total.wins == ended.filter { $0.data.outcome == .won }.count,
               "statistics match the history list")
        state.showStats = true
        saveView(Dashboard(app:state),"stats",size:window.contentView!.bounds.size)
        // Many decks, a long name, ties, an unknown deck and every class.
        let real = state.stats
        func record(_ i: Int, _ deck: Deck?, _ outcome: MatchOutcome) -> GameRecord {
            GameRecord(id:String(i),time:Date(timeIntervalSince1970:1_790_000_000+Double(i)*9000),deck:deck,
                       data:.init(outcome:outcome,opponentClass:HeroClass.all[i%11].id,gameType:"GT_RANKED",format:"FT_STANDARD"))
        }
        let names = ["示例萨（新版）","一个名字特别长而且还带版本说明的测试套牌 2026-12","快攻","控制","中速",""]
        state.stats = Stats((0..<120).map { i in
            var cards = game.deck!.cards
            if i%12 == 0 { cards[cards.keys.first!] = nil }
            return record(i,i%6 == 5 ? nil : Deck(name:names[i%6],code:"",cards:cards),i%29 == 0 ? .tied : i%7 < 4 ? .won : .lost)
        })
        verify(state.stats.decks.count == 6 && state.stats.classes(nil).count == 11 && state.stats.total.ties > 0,"crowded statistics")
        saveView(Dashboard(app:state),"statsFull",size:window.contentView!.bounds.size)
        saveView(Dashboard(app:state),"statsMedium",size:CGSize(width:700,height:540))
        saveView(Dashboard(app:state),"statsNarrow",size:CGSize(width:420,height:540))
        state.stats = real
        var begun = game
        begun.data.outcome = .playing
        state.apply(Update(live:begun,changed:true))
        verify(!state.showStats && state.current?.data.outcome == .playing,"a new match replaces the statistics page")
        state.apply(Update(changed:true))
        print("OK desktop and live layouts",sizes.count,"geometries x 3 zoom levels")
        state.selected = game.id
        selectPage(1,in:window.contentView!)
        func rows(mine: Bool) -> [CardSpot] {
            CardSpot.all.allObjects.filter { $0.window === window && $0.hover === overlays.hover && $0.mine == mine && $0.place != nil }
                .sorted { $0.place!.midY > $1.place!.midY }
        }
        // The rows of the main window open the same panels, with no sidebar around.
        func testWindowRows(_ done: @escaping () -> Void) {
            let hover = overlays.hover
            hover.testLocation = .zero // the real pointer may rest on the window
            func point(_ spot: CardSpot) {
                hover.testLocation = middle(spot.place!)
                hover.wake()
                hover.check()
            }
            verify(rows(mine:true).first?.match?.data.remaining == game.deck!.cards,"the original deck looks for related cards in all of it")
            selectPage(2,in:window.contentView!)
            func groups(_ spot: CardSpot) -> [RelatedGroup] {
                Related.shared.groups(for:spot.card!,in:RelatedContext(game.data,deck:game.deck,mine:spot.mine,details:.shared))
            }
            func marked() -> [CardSpot] { CardSpot.all.allObjects.filter { ($0.layer?.borderWidth ?? 0) > 0 } }
            func check(_ spot: CardSpot, _ name: String) {
                hover.check()
                guard let face, let list, let card = hover.testFace else { verify(false,name+" "+hover.testState); return }
                print("Main window hover",spot.card!.name,card.rect,list.frame)
                verify(hover.testShown == spot.card && card.card == spot.card && !face.ignoresMouseEvents && !list.ignoresMouseEvents &&
                       !list.canBecomeKey && window.isKeyWindow,name)
                let group = card.rect.union(list.frame)
                verify(follows(card,list,spot.list!) && isLevel(card.rect,spot.place!,in:window.screen!.visibleFrame) && window.screen!.visibleFrame.contains(group) && marked() == [spot],
                       "from the marked row outwards: the card, then its explanation")
                verify(isBare(face,card.rect),"the card has nothing behind it")
                saveTable([face,list],spot.mine ? "windowMine" : "windowTheirs")
            }
            var mine: [CardSpot] = [], theirs: [CardSpot] = [], long: CardSpot!, short: CardSpot!, other: CardSpot!
            steps([(0.4,{
                save(window,"draws")
                mine = rows(mine:true)
                theirs = rows(mine:false)
                print("Rows",mine.map { $0.card!.name },theirs.map { $0.card!.name + ($0.created ? "*" : "") })
                verify(mine.count > 3 && mine.map(\.card) == (game.data.draws.reversed().map(\.card)+(game.data.opening ?? [])).prefix(mine.count).map { $0 } &&
                       theirs.count > 3 && theirs.map(\.card) == game.data.plays.suffix(theirs.count).reversed().map(\.card) &&
                       theirs.map(\.created) == game.data.plays.suffix(theirs.count).reversed().map { $0.created == true },"main window rows")
                hover.wake()
                verify(!hover.testRunning && panels(visible:false),"nothing runs away from the rows")
                long = mine.first { groups($0).contains(where:\.isLong) }
                short = mine.first { !groups($0).isEmpty && !groups($0).contains(where:\.isLong) }
                other = theirs.first { !groups($0).isEmpty } ?? theirs[0]
                verify(long != nil && short != nil,"rows with a long and a short list")
                point(long)
                verify(hover.testRunning && face == nil && list == nil,"a row wakes the hover")
            }),(0.6,{
                check(long,"card in the main window")
                verify(hover.testUses != nil && hover.testList == nil && part == nil,"a long list starts with what it is good for")
                // Below the card, there are rows of the other column in front of the overview.
                let card = hover.testFace!.rect
                verify(card.minY-list!.frame.minY > 20,"the card is lower than its overview")
                move(CGPoint(x:card.midX,y:(card.minY+list!.frame.minY)/2))
            }),(0.55,{
                verify(hover.testShown == long.card && list != nil,"a slow way past the card keeps everything open")
            }),(0.65,{
                verify(hover.testShown != long.card,"staying there does not")
                point(long)
            }),(0.6,{
                verify(hover.testShown == long.card && hover.testUses != nil,"back on the row")
                // The window of the card is slightly larger than the card.
                move(CGPoint(x:hover.testFace!.rect.midX,y:hover.testFace!.rect.maxY+4))
            }),(0.5,{
                verify(hover.testShown == long.card && face != nil,"the edge of its window belongs to the card")
                point(long)
            }),(0.1,{
                // The card stands between the row and the overview. A slow hand has to get across it.
                var kept = true
                glide(middle(hover.testUses!.layout.rows[longest(hover.testUses!)].rect,list!),1.1,each:{
                    kept = kept && hover.testShown == long.card && list != nil
                },then:{ verify(kept,"the way across the card keeps everything open") })
            }),(1.7,{
                guard let part, let list, let cards = hover.testPart else { verify(false,"cards for a use in the main window"); return }
                let beyond = part.frame.minX > list.frame.minX
                print("Main window cards",part.frame,cards.cards.count,beyond ? "beyond the overview" : "in place of the card")
                verify(!part.ignoresMouseEvents && !part.canBecomeKey && window.isKeyWindow && window.screen!.visibleFrame.contains(part.frame) &&
                       abs(beyond ? part.frame.minX-list.frame.maxX-6 : list.frame.minX-part.frame.maxX-6) <= 1 && (face != nil) == beyond,
                       "resting on a use shows its cards right next to it")
                move(middle(cards.layout.rect(min(1,cards.cards.count-1)),part))
            }),(0.5,{
                guard let part, let cards = hover.testPart else { verify(false,"cards stay open"); return }
                verify(cards.lit == min(1,cards.cards.count-1) && hover.testPicked == nil,"resting on a card enlarges it in its place")
                saveTable([list!,part]+(face.map { [$0] } ?? []),"windowPart")
                // The wheel belongs to the pages now. Over the rows it scrolls them.
                move(.zero)
            }),(0.5,{
                verify(face == nil && list == nil && part == nil && !hover.testRunning && marked().isEmpty,"everything closes away from the rows and lists")
                point(short)
            }),(0.6,{
                check(short,"card with a short list")
                verify(hover.testList != nil && hover.testUses == nil,"a few cards are listed at once")
                // Scrolling closes it. The row that ends up under the pointer waits its turn.
                let clip = short.enclosingScrollView!.contentView
                clip.scroll(to:CGPoint(x:0,y:clip.bounds.minY+rows(mine:true)[0].frame.height))
                short.enclosingScrollView!.reflectScrolledClipView(clip)
                hover.check()
                verify(face == nil && list == nil,"scrolling closes the card")
            }),(0.4,{
                hover.check()
                let under = rows(mine:true).first { $0.place!.contains(hover.testLocation!) }
                verify(face != nil && under != nil && hover.testShown == under?.card,"next card after scrolling")
                move(.zero) // its popups can cover the next row
            }),(0.5,{
                point(other)
            }),(0.6,{
                check(other,"opponent's card in the main window")
                state.hoverCards = false
                hover.check()
                hover.wake()
                verify(face == nil && list == nil && !hover.testRunning,"hover setting covers the main window")
                state.hoverCards = true
                point(other)
            }),(0.4,{
                hover.check()
                verify(face != nil,"hover returns")
                move(.zero)
            }),(0.4,{
                verify(face == nil && list == nil && !hover.testRunning,"leaving the rows stops the hover")
                done()
            })])
        }
        /// Both uses ask the AI and the model that were chosen for them. AgentsCheck covers the choice itself.
        func testChoice() {
            final class Memory: UserDefaults { // never reaches the disk
                private var kept: [String: Any] = [:]
                override func string(forKey name: String) -> String? { kept[name] as? String }
                override func data(forKey name: String) -> Data? { kept[name] as? Data }
                override func dictionary(forKey name: String) -> [String: Any]? { kept[name] as? [String: Any] }
                override func set(_ value: Any?,forKey name: String) { kept[name] = value }
            }
            let store = Memory(suiteName:nil)!
            var asked: [String] = [], isBroken = true
            let ai = AgentDesk(store:store,places:.init(codex:{ nil },claude:{ nil },apps:[]),askers:[.codex:{ question,done in
                asked.append(question.model)
                done(.failure(isBroken ? .gone : .busy))
                return {}
            }])
            let other = AppState(ai:ai), question = Question(role:"",text:"",shape:"{}",limit:1)
            ai.choose(AIModel(id:"gpt-1-luna",name:"Luna"),for:.advice)
            _ = other.counter.ask(question) { _ in }
            _ = other.advisor.ask(question) { _ in }
            verify(asked == ["gpt-6.3-astra","gpt-1-luna"],"each use asks its own model \(asked)")
            isBroken = false
            let tall = saveView(AgentPicker(desk:ai,use:.advice),"agents")
            verify(tall.width == 372 && tall.height <= window.contentView!.bounds.height,"the choice fits the window \(tall)")
        }
        // Asks nobody: the answers are stored ones. CodexCheck and AgentsCheck cover the programs that would be asked.
        func testCounter(_ done: @escaping () -> Void) {
            let hover = overlays.hover, desk = state.counter, size = window.contentView!.bounds.size
            func draw(_ name: String) {
                for (suffix,size) in [("",size),("Medium",CGSize(width:700,height:540)),("Narrow",CGSize(width:420,height:540))] {
                    saveView(Dashboard(app:state).environment(\.cardHover,hover),name+suffix,size:size)
                }
            }
            /// What the page shows of the answer on it.
            func shown(_ result: CounterResult?) -> String {
                guard let result else { return "-" }
                let plan = result.plan
                return "\(result.title) \(result.date) \(plan.dust) \(plan.deck.code) \(result.foe.deck.code) \(plan.why) \(plan.core) \(plan.weakness) \(plan.keep) \(plan.turns) \(plan.watch) " +
                    [plan.deck,result.foe.deck].map { "\($0.cards.map { "\($0.key.id) \($0.value)" }.sorted())" }.joined()
            }
            guard let book = desk.book, let file = try? Data(contentsOf:URL(fileURLWithPath:"Tests/CounterAnswers.json")),
                  let stored = try? JSONSerialization.jsonObject(with:file) as? [[String: Any]], let code = stored[0]["foe"] as? String,
                  let foe = try? book.recognise(code) else { verify(false,"stored answers"); return }
            // The question lists a card as "H26 牌名 2费…". The stored answers have its ID instead of the short code.
            let lines = book.question(against:foe).text.split(separator:"\n").filter { !$0.contains("张 ") }
            func short(_ id: Substring) -> String {
                guard let card = table.card(id:String(id)) else { return "Z999" }
                return lines.first { $0.contains(" \(card.name) \(card.cost)费") }.map { String($0.prefix { $0 != " " }) } ?? "Z999"
            }
            func coded(_ value: Any) -> Any {
                if let fields = value as? [String: Any] { return fields.reduce(into:[String: Any]()) { $0[$1.key] = $1.key == "card" ? short(($1.value as! String)[...]) : coded($1.value) } }
                if let list = value as? [Any] { return list.map(coded) }
                if let text = value as? String { return text.replacing(#/\[([A-Za-z0-9_]+)\]/#) { "["+short($0.1)+"]" } }
                return value
            }
            func answer(_ i: Int) -> Data { try! JSONSerialization.data(withJSONObject:coded(stored[i]["answer"]!)) }
            var asked: [Question] = [], stopped = 0, reply: ((Result<Data, AskFailure>) -> Void)?
            desk.ask = { question, done in
                asked.append(question)
                reply = done
                return { stopped += 1; reply = nil }
            }
            testChoice()
            func words(_ view: NSView) -> [ProseView] { (view as? ProseView).map { [$0] } ?? view.subviews.flatMap(words) }
            func spots(_ mine: Bool) -> [CardSpot] {
                CardSpot.all.allObjects.filter { $0.window === window && $0.hover === hover && $0.mine == mine && $0.place != nil && $0.match?.id.hasPrefix("counter") == true }
            }
            func point(_ spot: CardSpot) {
                hover.testLocation = middle(spot.place!)
                hover.wake()
                hover.check()
            }
            hover.testLocation = .zero
            state.showStats = true
            state.showCounter = true
            verify(!state.showStats && desk.foe == nil && desk.stage == .idle && asked.isEmpty && desk.results.isEmpty && desk.look == nil,"the page starts empty and asks nothing")
            draw("counterEmpty")
            desk.text = "AAECA乱码"
            verify(desk.foe == nil && desk.note != nil,"a broken code: "+(desk.note ?? ""))
            draw("counterWrong")
            desk.text = "### 某某的套牌\n# 职业：牧师\n\(code)\n# 要使用这副套牌，请先复制"
            verify(desk.foe?.heroClass == "PRIEST" && desk.note == nil && asked.isEmpty,"a deck is shown before anything is sent")
            draw("counterFound")
            var bad = coded(stored[0]["answer"]!) as! [String: Any]
            bad["cards"] = Array((bad["cards"] as! [Any]).dropLast())
            let short29 = try! JSONSerialization.data(withJSONObject:bad)
            func fields(_ view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []).filter(\.isEditable) + view.subviews.flatMap(fields) }
            steps([(0.3,{
                verify(desk.text == code,"only the code stays in the field")
                let field = fields(window.contentView!).first!
                verify(field.stringValue == code && window.makeFirstResponder(field),"the field")
                field.currentEditor()!.selectAll(nil)
                (field.currentEditor() as! NSTextView).insertText("代码：\(stored[2]["foe"] as! String) # 猎人",replacementRange:NSRange(location:0,length:field.stringValue.utf16.count))
            }),(0.4,{
                let field = fields(window.contentView!).first!, hunter = stored[2]["foe"] as! String
                verify(desk.foe?.heroClass == "HUNTER" && desk.text == hunter && field.stringValue == hunter,"also while typing in it: "+field.stringValue)
                window.makeFirstResponder(nil)
                desk.text = code
            }),(0.3,{
                desk.begin()
                desk.begin()
                verify(desk.isAsking && asked.count == 1,"one question at a time")
                draw("counterWaiting")
                desk.cancel()
                verify(!desk.isAsking && stopped == 1 && desk.foe != nil && desk.plan == nil && desk.results.isEmpty,"cancelled, and nothing is kept")
                desk.begin()
                reply?(.failure(.signedOut))
                verify(desk.stage == .failed(AskFailure.signedOut.text),"a failure is explained: "+AskFailure.signedOut.text)
                draw("counterFailed")
                desk.begin()
                reply?(.success(short29))
                verify(desk.isAsking && desk.plan == nil && asked.count == 4 && asked[3].text.contains("它不能用，原因"),"a deck against the rules goes back once")
                draw("counterAgain")
                reply?(.success(short29))
                if case .failed(let reason) = desk.stage { verify(desk.plan == nil && desk.results.isEmpty && asked.count == 4,"and is never shown or kept: "+reason) } else { verify(false,"second bad deck") }
                desk.begin()
                state.showCounter = false // the answer comes while another page is open
                reply?(.success(answer(0)))
                state.showCounter = true
                verify(desk.stage == .idle && desk.plan?.heroClass == "HUNTER" && desk.plan?.deck.cards.values.reduce(0,+) == 30,"the answer waits on its page")
                draw("counter")
                saveView(Dashboard(app:state).environment(\.cardHover,hover),"counterLong",size:CGSize(width:size.width,height:2200))
            }),(0.5,{
                verify(window.contentView.map(words)?.isEmpty == false && !spots(true).isEmpty,"cards to hover")
                let plan = desk.plan!, texts = words(window.contentView!)
                // One that goes on in the next line has two places, each at least a character wide.
                let names = texts[0].spots
                verify(names.count >= 2 && names.allSatisfy { spot in
                    let rect = texts[0].convert(spot.bounds,from:spot)
                    return rect.width > 14 && rect.height > 14 && texts[0].bounds.insetBy(dx:-3,dy:-3).contains(rect) && abs(spot.list!.width-rect.width) <= 1 && (plan.deck.cards[spot.card!] != nil) == spot.mine
                },"the names in the text: "+names.map { $0.card!.name }.joined(separator:"、"))
                point(names.first { !$0.mine && $0.place != nil }!)
            }),(0.6,{
                hover.check()
                let spot = words(window.contentView!)[0].spots.first { !$0.mine && $0.place != nil }!
                guard let card = hover.testFace else { verify(false,"a card named in the text "+hover.testState); return }
                verify(hover.testShown == spot.card && card.card == spot.card && window.screen!.visibleFrame.contains(card.rect) &&
                       abs(spot.place!.minX-card.rect.maxX-6) <= 1 && isLevel(card.rect,spot.place!,in:window.screen!.visibleFrame),"a name in the text opens its card right beside it: "+card.card.name)
                saveTable([face,list].compactMap { $0 },"counterHoverText")
                move(.zero)
            }),(0.5,{
                verify(face == nil && list == nil,"and closes it")
                // A row of the new deck, which is the column on the right.
                let edge = spots(true).map { $0.place!.minX }.max()!
                let column = spots(true).filter { $0.place!.minX == edge }.sorted { $0.place!.maxY > $1.place!.maxY }, right = column[2]
                verify(column.map(\.card) == desk.plan!.deck.cards.sorted(by:cardOrder).prefix(column.count).map(\.key),"the new deck by cost")
                verify(right.match?.data.remaining == desk.plan!.deck.cards,"related cards are looked up in the new deck")
                point(right)
            }),(0.6,{
                hover.check()
                guard let card = hover.testFace, let spot = CardSpot.all.allObjects.first(where:{ ($0.layer?.borderWidth ?? 0) > 0 }) else { verify(false,"a card of the new deck "+hover.testState); return }
                verify(card.card == spot.card && isLevel(card.rect,spot.place!,in:window.screen!.visibleFrame) && isBare(face!,card.rect),"a row of the new deck opens its card: "+card.card.name)
                if let list { verify(follows(card,list,spot.list!),"and behind it what it does") }
                saveTable([face,list].compactMap { $0 },"counterHover")
                move(.zero)
                desk.text = stored[2]["foe"] as! String
                verify(desk.plan == nil && desk.foe?.heroClass == "HUNTER","another deck has no answer yet")
                desk.text = code
                verify(desk.plan != nil && asked.count == 5,"the first one still has its own")
                state.showStats = true
                verify(!state.showCounter && desk.plan != nil,"only one page is open")
                state.showCounter = true
                var begun = game
                begun.data.outcome = .playing
                state.apply(Update(live:begun,changed:true))
                verify(!state.showCounter && desk.plan != nil && state.current?.data.outcome == .playing,"a new match replaces the page, not its answer")
                state.apply(Update(changed:true))
                state.selected = game.id
                desk.begin()
                desk.book = book
                verify(!desk.isAsking && stopped == 2 && desk.plan != nil && desk.foe != nil && desk.stage != .idle,"new card data stops the question, the answer before it stays")
                state.showCounter = true
                draw("counterUpdated")
                desk.text = ""
                verify(desk.plan == nil && desk.note == nil && desk.stage == .idle && desk.results.count == 1,"an empty field explains nothing")
                // The history: the same deck again, and another one.
                desk.text = code
                let first = desk.results[0]
                desk.begin()
                desk.look = .list
                verify(desk.isAsking,"the older answers can be read meanwhile")
                draw("counterHistoryAsking")
                desk.look = .result(first.id)
                desk.again(first)
                verify(desk.look == .result(first.id) && asked.count == 7 && shown(desk.opened) == shown(first),"one question at a time, also from there")
                reply?(.success(answer(1)))
                verify(desk.results.count == 2 && desk.results[1].id == first.id && desk.opened?.id == first.id && desk.own?.id == desk.results[0].id,
                       "the same deck twice: both are kept, and the open one stays open")
                draw("counterOpened")
                saveView(Dashboard(app:state).environment(\.cardHover,hover),"counterOpenedLong",size:CGSize(width:size.width,height:2200))
            }),(0.4,{
                verify(!spots(true).isEmpty && spots(false).contains { $0.superview?.superview is NSScrollView },"cards to hover in an older answer")
                desk.look = nil
                verify(desk.plan?.deck.code == desk.results[0].plan.deck.code && desk.results[0].plan.deck.code != desk.results[1].plan.deck.code,"the newest one is on the page itself")
                desk.text = stored[2]["foe"] as! String
                desk.begin()
                reply?(.success(answer(2)))
                desk.look = .list
                verify(desk.results.count == 3 && desk.results.map(\.time) == desk.results.map(\.time).sorted(by:>) && desk.summary == desk.results[0].title,"three, the newest first: "+desk.results.map(\.title).joined(separator:"、"))
                draw("counterHistory")
                // As if the app was opened again. A damaged file is among them now.
                try! Data("{".utf8).write(to:CounterStore().folder.appendingPathComponent("damaged.json"))
                let later = CounterDesk()
                later.ask = { _, _ in verify(false,"nothing is asked by itself"); return {} }
                later.book = book
                verify(later.results.map(\.id) == desk.results.map(\.id) && later.results.map(shown) == desk.results.map(shown) && later.broken == 1,"all of them are there after a new start, word for word")
                verify(later.look == nil && later.text == stored[2]["foe"] as! String && shown(later.own) == shown(desk.results[0]) && later.summary == desk.summary && later.stage == .idle,"which begins with the last one: "+later.summary)
                // Many, and the longest names in the smallest window.
                let folder = CounterStore().folder, files = try! FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil).filter { $0.lastPathComponent != "damaged.json" }
                let hunters = Related.shared.pool.filter { $0.cardClass == "DEMONHUNTER" }.prefix(15)
                for i in 0..<30 {
                    var file = try! JSONSerialization.jsonObject(with:Data(contentsOf:files[i%files.count])) as! [String: Any]
                    file["time"] = Date().timeIntervalSince1970-Double(i+1)*86_400*17
                    file["heroClass"] = i%2 == 0 ? "DEMONHUNTER" : "DEATHKNIGHT"
                    if i%2 == 1 { file["foe"] = ["code":"AAE\(i)","cards":Dictionary(uniqueKeysWithValues:hunters.map { ($0.id,2) })] as [String: Any] }
                    try! JSONSerialization.data(withJSONObject:file).write(to:folder.appendingPathComponent("more-\(i).json"))
                }
                desk.look = .result("gone")
                let many = CounterDesk()
                many.book = book
                many.look = .list
                verify(many.results.count == 33 && many.results.contains { $0.date.contains("年") } && many.results.contains { $0.title == "死亡骑士，克制恶魔猎手" },"many of them")
                for (name,size) in [("",CGSize(width:900,height:640)),("Narrow",CGSize(width:360,height:540)),("Long",CGSize(width:360,height:3200))] {
                    saveView(CounterPage(app:state,desk:many,narrow:size.width < 580).environment(\.cardHover,hover).foregroundStyle(Ink.text).background(Ink.bg).tint(Ink.gold),"counterMany"+name,size:size)
                }
                desk.book = book
                verify(desk.look == .list,"an answer that isn't there leads back to the list")
                desk.look = nil
                desk.text = ""
            }),(0.3,done)])
        }
        func panels(visible: Bool) -> Bool { overlays.checkPanels.allSatisfy { $0.isVisible == visible } }
        // The player adds a result that was never logged, and takes it back.
        func testResults(_ done: @escaping () -> Void) {
            guard let cut = state.history.first(where:{ $0.data.outcome == .incomplete && $0.isRanked }) else {
                print("No match without a result in these logs"); done(); return
            }
            let before = state.stats.total
            func now() -> Match? { state.history.first { $0.id == cut.id } }
            steps([(0,{
                state.selected = cut.id
                saveView(Dashboard(app:state),"cut",size:window.contentView!.bounds.size)
                saveView(Dashboard(app:state),"cutNarrow",size:CGSize(width:420,height:540))
                state.settle(cut,as:.lost)
            }),(0.5,{
                verify(now()?.data.outcome == .lost && now()?.byHand == true && state.stats.total.losses == before.losses+1 &&
                       state.stats.total.wins == before.wins && state.current?.id == cut.id && state.trouble == nil,"a result added by hand")
                saveView(Dashboard(app:state),"settled",size:window.contentView!.bounds.size)
                state.settle(now()!,as:nil)
            }),(0.5,{
                verify(now()?.data.outcome == .incomplete && now()?.byHand == nil && state.stats.total == before,"and taken back")
                state.selected = game.id
            }),(0.3,{
                selectPage(1,in:window.contentView!) // a match opens on what was left
            }),(0.3,done)])
        }
        // Drawn only. Pressing it would open Battle.net.
        state.running = false
        verify(!state.starting && (GameStart.client != nil || state.trouble == nil),"nothing starts by itself")
        saveView(GameButton(app:state),"start")
        saveView(Dashboard(app:state),"narrowest",size:CGSize(width:360,height:540))
        state.running = true
        saveView(GameButton(app:state),"return")
        state.running = false
        later(0.3) {
            selectPage(1,in:window.contentView!) // another match than before began with the first page
            later(0.3) { testResults { testWindowRows { testCounter { testSidebars() } } } }
        }
        func testSidebars() {
        state.togglePreview()
        later(0.4) {
            // AppKit may also show a floating Help panel over a history row.
            let panels = overlays.checkPanels
            verify(panels.allSatisfy { $0.isVisible && !$0.canBecomeKey &&
                $0.level.rawValue >= NSWindow.Level.floating.rawValue &&
                !$0.ignoresMouseEvents && $0.frame.width > 120 && $0.frame.height >= 80 },"preview geometry & drag")
            let leftFrame = panels[0].frame, rightFrame = panels[1].frame
            print("Window placement",leftFrame,window.frame,rightFrame)
            verify(leftFrame.maxY == rightFrame.maxY && window.frame.maxY == leftFrame.maxY &&
                   leftFrame.maxX < window.frame.minX && window.frame.maxX < rightFrame.minX &&
                   abs((window.frame.minX-leftFrame.maxX)-(rightFrame.minX-window.frame.maxX)) <= 1,
                   "three aligned windows with equal gaps")
            for (i,p) in panels.enumerated() { save(p,"side"+String(i)) }
            state.locked = true
            verify(panels.allSatisfy { $0.ignoresMouseEvents },"click-through")
            if !window.isKeyWindow {
                print("Active",NSApp.isActive,"key",NSApp.keyWindow?.title ?? "-","front",NSWorkspace.shared.frontmostApplication?.localizedName ?? "-")
            }
            verify(window.isKeyWindow,"focus stays in the main window")
            let layout = overlays.checkLayout!
            verify(!layout.used.isEmpty && layout.used.map(\.card) == game.data.ownPlays!.suffix(layout.used.count).reversed().map(\.card) &&
                   layout.used.map(\.turn) == game.data.ownPlays!.suffix(layout.used.count).reversed().map(\.turn),"what we played last, newest first")
            // Our hand is there with and without the lists.
            let whole = overlays.checkFrame
            state.showRelated = false
            verify(layout.hand.reduce(0) { $0+$1.count! } == game.data.hand!.count && overlays.checkFrame == whole &&
                   overlays.checkLayout!.hand.map(\.card) == layout.hand.map(\.card),"the whole hand, whatever the setting for the lists")
            state.showRelated = true
            print("Hand rows",layout.hand.map(\.card.name),"of",game.data.hand!.count,"used",layout.used.count,"of",game.data.ownPlays!.count)
            func groups(_ slot: DeckLayout.Slot, mine: Bool) -> [RelatedGroup] {
                Related.shared.groups(for:slot.card,in:RelatedContext(game.data,deck:game.deck,mine:mine,details:.shared))
            }
            let hover = overlays.hover, all = layout.deck+layout.hand+layout.used
            guard let i = all.firstIndex(where:{ groups($0,mine:true).contains(where:\.isLong) }), i+1 < layout.deck.count,
                  let short = all.first(where:{ !groups($0,mine:true).isEmpty && !groups($0,mine:true).contains(where:\.isLong) }),
                  let inHand = layout.hand.first(where:{ !groups($0,mine:true).isEmpty }) else {
                verify(false,"cards with a long and a short list, and one in our hand"); return
            }
            func place(_ slot: DeckLayout.Slot) -> CGRect { layout.screenFrame(slot,in:overlays.checkFrame) }
            let slot = all[i], rect = place(slot), below = all[i+1]
            var uses: PurposeList!, open: FaceList!, line = 0, placed = CGRect.zero, cardRect = CGRect.zero
            /// One slow notch of a mouse wheel is enough, and quick ones don't skip pages.
            func notch(_ lines: Double) {
                let raw = CGEvent(scrollWheelEvent2Source:nil,units:.line,wheelCount:1,wheel1:lines < 0 ? -1 : 1,wheel2:0,wheel3:0)
                raw?.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1,value:lines)
                guard let raw, let event = NSEvent(cgEvent:raw) else { verify(false,"scroll event"); return }
                print("Notch",event.scrollingDeltaY,"precise",event.hasPreciseScrollingDeltas)
                NSApp.sendEvent(event)
            }
            steps([(0,{
                move(middle(rect))
                verify(face == nil && list == nil,"passing over a row opens nothing")
            }),(0.5,{
                // A held mouse button closes the card, as it does while a card is being played.
                if face == nil { print("No card face. Mouse buttons",NSEvent.pressedMouseButtons,"trail",hover.testState) }
                uses = hover.testUses
                guard let list, let card = hover.testFace, uses != nil else { verify(false,"locked deck row hover, and what its list is good for"); return }
                save(face!,"tip")
                print("Overview",slot.card.name,list.frame,"face",card.rect,uses.layout.rows.count,"lines")
                verify(!list.ignoresMouseEvents && !list.canBecomeKey && window.isKeyWindow,"the overview keeps clicks to itself and never takes focus")
                verify(card.card == slot.card && follows(card,list,overlays.checkFrame) && isLevel(card.rect,rect,in:overlays.checkArea) &&
                       overlays.checkArea.contains(card.rect.union(list.frame)),"the card next to the deck, its explanation behind it")
                verify(isBare(face!,card.rect),"the card lies on the table without a plate")
                cardRect = card.rect
                save(list,"uses")
                saveTable(panels+[face!,list],"hoverUses")
                line = longest(uses)
                // On a slanting way into it, the pointer crosses the row below.
                move(CGPoint(x:rect.minX+34,y:rect.midY))
            }),(0.2,{
                var kept = true
                glide(CGPoint(x:list!.frame.maxX-12,y:place(below).midY-6),each:{
                    kept = kept && hover.testShown == slot.card && hover.testUses === uses && list != nil
                },then:{
                    verify(kept,"a slanting way keeps the lists")
                    move(middle(uses.layout.rows[line].rect,list!))
                })
            }),(0.9,{
                open = hover.testPart
                guard let part, let list, open != nil else { verify(false,"cards for the chosen use"); return }
                print("Cards for a use",part.frame,open.layout.pages.count,"pages")
                verify(uses.lit == line && !part.ignoresMouseEvents && !part.canBecomeKey && window.isKeyWindow,"resting on a use lists its cards, without any key")
                verify(abs(part.frame.maxX+6-list.frame.minX) <= 1 && overlays.checkArea.contains(part.frame) && !part.frame.intersects(panels[0].frame),
                       "its cards stand beside the overview, clear of the other sidebar")
                verify(face != nil && hover.testFace?.card == slot.card && hover.testFace?.rect == cardRect,"the hovered card stays where it is")
                let first = open.cards, last = open.layout.pages.count-1
                for _ in 0...last { hover.turnPage(1) }
                verify(open.page == last && (last == 0 || open.cards != first),"turn to the last page")
                for _ in 0...last { hover.turnPage(-1) }
                verify(open.page == 0 && open.cards == first,"turn back to the first page")
                if last > 0 {
                    notch(-0.1)
                    verify(open.page == 1,"mouse wheel turns the page")
                    notch(0.1)
                    verify(open.page == 1,"one page at a time")
                }
                // Drawing something else changes nothing here.
                let index = state.history.firstIndex { $0.id == game.id }!, page = open.page
                if let other = game.data.remaining.first(where: { $0.key != slot.card && $0.value > 1 })?.key {
                    state.history[index].data.remaining[other]! -= 1
                    state.refresh?()
                    verify(overlays.checkLayout?.match.data.remaining[other] == 1 && hover.testUses === uses && hover.testPart === open && open.page == page,
                           "a draw keeps the page")
                    state.history[index] = game
                    state.refresh?()
                }
                for _ in 0...last { hover.turnPage(-1) }
                // The way there leads over other uses.
                var kept = true, calm = true
                placed = part.frame
                glide(middle(open.layout.rect(min(3,open.cards.count-1)),part),each:{
                    kept = kept && hover.testPart === open
                    calm = calm && open.lit == nil
                },then:{ verify(kept && calm,"the way to the cards keeps them, and nothing grows on it") })
            }),(0.9,{
                guard let part, let list else { verify(false,"cards for the chosen use"); return }
                verify(open.lit == min(3,open.cards.count-1) && hover.testPicked == nil && hover.testFace?.card == slot.card && part.frame == placed,
                       "resting on a card enlarges it in its place, without another window")
                verify(window.isKeyWindow,"focus stays in the main window")
                save(part,"related")
                saveTable(panels+[face!,list,part],"hover")
                saveTable([panels[1],face!,list,part],"hoverAlone",alone:true)
                move(middle(rect))
                verify(isPlain(slot) && hover.testPart == nil,"back on the row, its own face returns")
            }),(0.1,{
                move(middle(place(below)))
            }),(0.3,{
                verify(hover.testShown == below.card,"the next row takes over")
                move(middle(rect))
            }),(0.4,{
                verify(hover.testShown == slot.card && list != nil,"and back")
                move(CGPoint(x:overlays.checkArea.midX,y:overlays.checkArea.minY+20))
            }),(0.4,{
                verify(face == nil && list == nil && part == nil,"moving away closes everything")
                move(middle(place(short)))
            }),(0.6,{
                guard let list, let card = hover.testFace, let model = hover.testList else { verify(false,"a short list "+short.card.name); return }
                print("Short list",short.card.name,list.frame,"face",card.rect)
                verify(hover.testUses == nil && !list.ignoresMouseEvents && follows(card,list,overlays.checkFrame),
                       "a few cards are listed at once")
                move(middle(model.cells[0].rect,list))
            }),(0.5,{
                verify(hover.testPicked == hover.testList?.cells[0].card && hover.testFace?.card == hover.testPicked && list != nil,"resting on one of them shows its face")
                saveTable([panels[1],list!,face!],"hoverShort",alone:true)
                // A card in our hand opens its list as well.
                move(middle(place(inHand)))
            }),(0.6,{
                verify(hover.testShown == inHand.card && face != nil && (list?.frame.maxX ?? .infinity) <= overlays.checkFrame.minX,"hand row opens its list")
                if let list { save(list,"handRelated") }
                // Down both sidebars, every card is beside its row and in one block with its list.
                let left = overlays.checkOpponentFrame
                let every = (layout.deck+layout.hand+layout.used).map { ($0.card,place($0),overlays.checkFrame) }
                    + overlays.checkOpponentSlots.map { ($0.card,CGRect(x:left.minX+$0.rect.minX,y:left.maxY-$0.rect.maxY,width:$0.rect.width,height:$0.rect.height),left) }
                var lists = 0
                steps([(0,{ move(.zero) }),(0.5,{})]+every.enumerated().flatMap { i, target -> [(Double,()->Void)] in
                    let (card,row,column) = target
                    return [(0,{ move(middle(row)) }),(i == 0 || every[i-1].2 != column ? 0.45 : 0.16,{
                        guard hover.testShown == card, let shown = hover.testFace else { verify(false,"row \(i) \(card.name): "+hover.testState); return }
                        if list != nil { lists += 1 }
                        if !isLevel(shown.rect,row,in:overlays.checkArea) || !(list.map { follows(shown,$0,column) } ?? true) {
                            verify(false,"\(card.name) at \(row) has its card at \(shown.rect), list \(String(describing:list?.frame))")
                        }
                        if i == layout.deck.count/2 { saveTable(panels+[face!]+(list.map { [$0] } ?? []),"hoverMiddle") }
                    })]
                }+[(0,{
                    verify(lists > 3,"\(every.count) rows with the card right beside them, \(lists) with a list")
                    testDraws()
                })])
            })])
            func isPlain(_ slot: DeckLayout.Slot) -> Bool { hover.testShown == slot.card && hover.testPicked == nil && face != nil && list != nil && part == nil }
            func testDraws() {
                let left = overlays.checkOpponentFrame, slots = overlays.checkOpponentSlots
                func pointTo(_ slot: DeckLayout.Slot) { move(CGPoint(x:left.minX+slot.rect.maxX-4,y:left.maxY-slot.rect.midY)) }
                let shown = slots.first(where:{ !groups($0,mine:false).isEmpty }) ?? slots[0]
                let plays = (0..<40).map { SeenPlay(card:held[$0%9],turn:1+$0/2) }
                var first = layout, table = CGRect.zero, room = CGRect.zero
                func isStill(_ now: DeckLayout) -> Bool {
                    let same = overlays.checkFrame == table && (now.deck+now.hand+now.used).map(\.rect) == (first.deck+first.hand+first.used).map(\.rect)
                    // The Dock can change its size at any moment, and the sidebar then fits itself in again.
                    if !same { print("Sidebar",table,"is now",overlays.checkFrame,"in",room,"now",overlays.checkArea) }
                    return (same || overlays.checkArea != room) && (now.deck+now.hand).map(\.card) == (first.deck+first.hand).map(\.card)
                }
                steps([(0,{
                    verify(!slots.isEmpty && slots.map(\.card) == game.data.plays.suffix(slots.count).reversed().map(\.card), "opponent row order")
                    move(middle(place(layout.used[0])))
                }),(0.6,{
                    verify(face != nil && hover.testShown == layout.used[0].card,"used row hover")
                    move(.zero)
                }),(0.4,{
                    verify(face == nil && list == nil,"pointer exit")
                    pointTo(shown)
                }),(0.35,{
                    verify(abs((hover.testFace?.rect.minX ?? 0)-left.maxX-6) <= 1 && face?.ignoresMouseEvents == (list == nil),
                           "left hover opens inward, and a card on its own lets clicks through")
                    if let face { save(face,"enemyText") }
                }),(0.9,{
                    print("Hover after loading",NSApp.isActive,state.preview,NSEvent.pressedMouseButtons,panels.map { $0.frame },NSApp.windows.filter { $0.isVisible }.map { $0.title })
                    guard let face else { verify(false,"left image panel missing"); return }
                    save(face,"enemyArt")
                    print("Opponent card art",shown.card.name,face.frame)
                    if let list {
                        verify(follows(hover.testFace!,list,left),"opponent's lists open the same way, mirrored")
                        saveTable([panels[0],list,face],"enemyRelated",alone:true)
                    } else { verify(groups(shown,mine:false).isEmpty,"no opponent card with a list in this game") }
                    for w in panels { save(w,w.frame.midX < overlays.checkFrame.midX ? "opponent" : "mine") }
                    let allSlots = slots + layout.deck + layout.hand + layout.used
                    print("Strip cache", allSlots.filter { CardArt.strips.cached($0.card.id) != nil }.count, "/", allSlots.count)
                    print("HD focus",allSlots.filter { FocusedArt.cached($0.card.id) != nil }.count, "/", allSlots.count)
                    pointTo(slots.last!)
                }),(0.4,{
                    verify(hover.testShown == slots.last!.card && (slots.count < 10 || (face?.frame.midY ?? .infinity) < left.midY), "last opponent row hover")
                    move(middle(rect))
                }),(0.4,{
                    verify(hover.testShown == slot.card && (face?.frame.maxX ?? .infinity) <= overlays.checkFrame.minX,"switch back to deck")
                    move(.zero)
                }),(0.4,{
                    // A secret goes up. Its rows push the plays down, and open the same card face.
                    let index = state.history.firstIndex { $0.id == game.id }!
                    state.history[index].data.secrets = secrets
                    state.refresh?()
                    let lines = overlays.checkOpponentSlots
                    verify(lines.prefix(6).allSatisfy { $0.hint != nil } && lines[6].card == slots[0].card && lines[6].rect.minY > slots[0].rect.minY,"secrets above the plays")
                    let frame = overlays.checkOpponentFrame
                    move(CGPoint(x:frame.minX+lines[1].rect.maxX-4,y:frame.maxY-lines[1].rect.midY))
                }),(0.6,{
                    verify(hover.testShown == overlays.checkOpponentSlots[1].card && face != nil,"a secret shows its card")
                    saveTable([panels[0],face!]+(list.map { [$0] } ?? []),"enemySecret",alone:true)
                    // A long match. The wheel goes back through what we played, and nothing else moves.
                    let index = state.history.firstIndex { $0.id == game.id }!
                    state.history[index] = game
                    state.history[index].data.ownPlays = plays
                    state.refresh?()
                    first = overlays.checkLayout!
                    table = overlays.checkFrame
                    room = overlays.checkArea
                    verify(first.skip == 0 && first.used.count < plays.count && first.used[0].card == plays.last!.card,"the latest of many cards")
                    move(middle(place(first.used[0])))
                }),(0.6,{
                    verify(hover.testShown == first.used[0].card && face != nil,"used row before the wheel turns")
                    notch(-0.1)
                    let now = overlays.checkLayout!
                    verify(now.skip == 1 && now.used[0].card == plays[38].card,"one notch goes back by one card")
                    verify(isStill(now),"nothing moves")
                    verify(hover.testShown == nil && face == nil,"the card closes as soon as its row moves away")
                }),(0.5,{
                    verify(hover.testShown == plays[38].card && face != nil,"the row that came under the pointer")
                    let start = ProcessInfo.processInfo.systemUptime
                    for _ in 0..<39 { notch(-0.1) }
                    print("Milliseconds for a notch",(ProcessInfo.processInfo.systemUptime-start)/39*1000)
                    var now = overlays.checkLayout!
                    verify(now.skip == plays.count-now.used.count && now.used.last!.card == plays[0].card && now.used.last!.turn == plays[0].turn && isStill(now),"back to the first card, in place")
                    notch(0.1)
                    verify(overlays.checkLayout!.skip == now.skip-1,"and forward again")
                    saveTable([panels[1]],"usedScrolled",alone:true)
                    // Elsewhere in the sidebar the wheel leaves them alone.
                    for other in [now.deck[0],now.hand[0]] {
                        move(middle(place(other)))
                        notch(-0.1)
                        verify(overlays.checkLayout!.skip == now.skip-1,"the wheel over another part")
                    }
                    state.refresh?()
                    verify(overlays.checkLayout!.skip == now.skip-1,"the place is kept while nothing is played")
                    let index = state.history.firstIndex { $0.id == game.id }!
                    state.history[index].data.ownPlays!.append(SeenPlay(card:held[9],turn:9))
                    state.refresh?()
                    now = overlays.checkLayout!
                    verify(now.skip == 0 && now.used[0].card == held[9],"the next card we play comes into view")
                    state.history[index] = game
                    state.refresh?()
                    move(.zero)
                }),(0.4,{
                    verify(face == nil && list == nil && window.isKeyWindow, "switch and release")
                    saveTable(panels)
                    if folder != nil {
                        let prior = state.scale
                        state.scale = AppState.scales.lowerBound
                        if let small = overlays.checkLayout {
                            verify(small.width <= layout.width && small.deck.map(\.card) == layout.deck.map(\.card), "compact deck identity")
                            for p in panels { save(p,p.frame.midX < overlays.checkFrame.midX ? "smallOpponent" : "smallMine") }
                        }
                        state.scale = prior
                    }
                    testExternal(game,panels:panels)
                })])
            }
        }
        }
    }
}
