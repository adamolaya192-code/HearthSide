import AppKit
import Combine
import SwiftUI

/// Where the button and what it opens go. The button only borrows free space in the row
/// with the countdown, so nothing in the sidebar moves for it.
enum AdvicePlace {
    static let gap: CGFloat = 6 // like the popups of the cards

    /// The type of button, as far as its size goes
    enum Look { case ask, ahead, choose, waiting, ready, again }

    static func size(_ look: Look, scale s: CGFloat) -> CGSize {
        let width: CGFloat
        switch look {
        case .ask: width = 73
        case .waiting: width = 86
        case .ready, .choose: width = 69
        case .ahead, .again: width = 79
        }
        return CGSize(width: round(width*s), height: round(20.5*s))
    }
    /// Inside the sidebar, from its top left corner. `y` and `height` are those of the row, without the line below it.
    static func button(_ look: Look, width: CGFloat, y: CGFloat, height: CGFloat, scale: CGFloat) -> CGRect {
        let size = size(look, scale: scale)
        return CGRect(x: ((width-size.width)/2).rounded(), y: y+((height-size.height)/2).rounded(), width: size.width, height: size.height)
    }
    /// On screen, with y pointing up: beside the sidebar, starting just above the button, on the side with more room.
    static func popup(_ size: CGSize, button: CGRect, column: CGRect, area: CGRect) -> CGRect {
        let toRight = area.maxX-column.maxX > column.minX-area.minX
        let x = toRight ? column.maxX+gap : column.minX-gap-size.width
        let y = button.maxY+8-size.height
        return CGRect(x: max(area.minX+5, min(area.maxX-5-size.width, x)), y: min(max(area.minY+5, y), area.maxY-5-size.height),
                      width: size.width, height: size.height)
    }
}

extension Advisor.State {
    func look(isAhead: Bool, isChoosing: Bool) -> AdvicePlace.Look {
        if isChoosing { return .choose }
        switch self {
        case .idle, .failed: return isAhead ? .ahead : .ask
        case .waiting: return .waiting
        case .ready: return .ready
        case .left: return .again
        }
    }
    /// What the pointer on the button opens
    func reading(isChoosing: Bool, plan: GamePlan? = nil) -> Reading? {
        var isOld = true, problem: String?
        if case .ready(_, let old) = self { isOld = old || isChoosing }
        if case .failed(let reason, _) = self { problem = reason }
        return advice == nil && problem == nil && plan == nil ? nil : Reading(advice: advice, isOld: isOld, problem: problem, plan: plan)
    }
    struct Reading: Equatable {
        let advice: Advice?
        let isOld: Bool // the board has changed since
        let problem: String? // why there is nothing newer
        var plan: GamePlan? = nil // for the whole match
    }
}

/// The button over the sidebar, and what opens while the pointer rests on it. The sidebar lets
/// clicks through to the game, so the button is a window of its own. It never takes the focus.
final class AdviceHover {
    /// Takes the clicks for the button, including the first one while another app is in front.
    private final class Pad: NSView {
        let host = NSHostingView(rootView: AdviceButton(state: .idle, isAhead: false, isChoosing: false, scale: 1))
        var click: () -> Void = {}
        private var isPressed = false { didSet { host.rootView.isPressed = isPressed } }

        init() {
            super.init(frame: .zero)
            host.sizingOptions = []
            host.autoresizingMask = [.width, .height]
            addSubview(host)
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { isPressed = true }
        override func mouseDragged(with event: NSEvent) { isPressed = isInside(event) }
        override func mouseUp(with event: NSEvent) {
            let counts = isPressed && isInside(event)
            isPressed = false
            if counts { click() }
        }
        private func isInside(_ event: NSEvent) -> Bool { bounds.contains(convert(event.locationInWindow, from: nil)) }
    }

    private let clearWay: () -> Void // for the popup
    private lazy var pad = Pad()
    private lazy var panel: PopoverPanel = {
        let panel = PopoverPanel("AI 分析", takesClicks: true)
        panel.hasShadow = false
        panel.contentView = pad
        pad.click = { [weak self] in self?.advisor?.click() }
        return panel
    }()
    private lazy var popup = PopoverPanel("AI 建议")
    private weak var advisor: Advisor?
    private weak var column: NSWindow?
    private var layout: DeckLayout?
    private var area = CGRect.zero
    private var state = Advisor.State.idle, isAhead = false, isChoosing = false, plan: GamePlan?
    private var shown: Advisor.State.Reading? // in the popup
    private var timer: Timer? // looks for the pointer while there is something to open
    private var pointer = (isOver: false, since: 0.0)
    private var watches: [AnyCancellable] = []

    init(clearWay: @escaping () -> Void) { self.clearWay = clearWay }

    /// `column` is the sidebar that `layout` belongs to.
    func display(_ advisor: Advisor, _ layout: DeckLayout, in column: NSWindow, area: CGRect) {
        (self.layout, self.column, self.area) = (layout, column, area)
        if self.advisor !== advisor || watches.isEmpty {
            self.advisor = advisor
            watches = [advisor.$state.combineLatest(advisor.$isAhead, advisor.$isChoosing, advisor.planner.$plan).sink { [weak self] in
                           guard let self else { return }
                           (state, isAhead, isChoosing, plan) = $0
                           place()
                       },
                       // The player can drag the sidebar away.
                       NotificationCenter.default.publisher(for: NSWindow.didMoveNotification, object: column).sink { [weak self] _ in self?.place() }]
        } else { place() }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
    /// There is neither a turn to ask about nor anything to read, or the sidebar is gone.
    func stop() {
        guard !watches.isEmpty else { return }
        watches = []
        watch(false)
        close()
        advisor?.endReading()
        panel.orderOut(nil)
    }

    private func place() {
        guard let layout, let column else { return }
        let f = layout.format, s = f.scale
        let rect = AdvicePlace.button(state.look(isAhead: isAhead, isChoosing: isChoosing), width: layout.width, y: layout.clockY, height: f.timer-6*s, scale: s)
        pad.host.rootView = AdviceButton(state: state, isAhead: isAhead, isChoosing: isChoosing, scale: s, isPressed: pad.host.rootView.isPressed)
        let frame = CGRect(x: column.frame.minX+rect.minX, y: column.frame.maxY-rect.maxY, width: rect.width, height: rect.height)
        // The button gets wider and narrower with its text, which is no reason to stop reading.
        let hasMoved = panel.frame.midX.distance(to: frame.midX).magnitude > 1 || panel.frame.maxY != frame.maxY
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        let reading = state.reading(isChoosing: isChoosing, plan: plan)
        if hasMoved || reading == nil { close() } else if shown != nil, shown != reading { open() }
        watch(reading != nil)
    }
    private func watch(_ on: Bool) {
        if !on { timer?.invalidate(); timer = nil; pointer = (false, 0) }
        guard on, timer == nil else { return }
        let timer = Timer(timeInterval: 1/30, repeats: true) { [weak self] _ in self?.look() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Opens or closes the popup. Like the cards, it isn't in a hurry when the pointer
    /// only passes, or slips off for a moment.
    private func look() {
        var place = NSEvent.mouseLocation, pressed = NSEvent.pressedMouseButtons, now = ProcessInfo.processInfo.systemUptime
        #if UI_CHECK
        if let testLocation { (place, pressed) = (testLocation, testButtons) }
        if let testTime { now = testTime }
        #endif
        let isInside = panel.frame.contains(place), isOver = isInside && pressed == 0
        if isOver != pointer.isOver { pointer = (isOver, now) }
        guard now-pointer.since >= (isOver ? 0.1 : 0.15) else { return }
        if isOver {
            if shown == nil { open() }
            advisor?.beginReading()
        } else {
            close()
            // Pressing the button closes the popup as well, but must not turn into a click on 「重新分析」.
            if !isInside { advisor?.endReading() }
        }
    }
    /// Also puts something newer in its place.
    private func open() {
        guard let reading = state.reading(isChoosing: isChoosing, plan: plan), let layout, let column else { return }
        // Whatever comes while the advice is being read goes below it, as far as there is room.
        let isRead = shown?.advice != nil && shown?.advice == reading.advice && popup.isVisible
        let height = isRead ? popup.frame.maxY-area.minY-5 : area.height-10
        shown = reading
        clearWay()
        let k = AdvicePopup.scale(beside: layout.format.scale)
        let place = { [panel, area] size in AdvicePlace.popup(size, button: panel.frame, column: column.frame, area: area).origin }
        if reading.advice != nil || reading.plan != nil {
            popup.show(AdvicePopup.fitting(reading, height: height, scale: k), position: place)
        } else if let reason = reading.problem { popup.show(AdviceFailure(reason: reason, scale: k), position: place) }
    }
    private func close() {
        guard shown != nil else { return }
        shown = nil
        popup.orderOut(nil)
    }
    #if UI_CHECK
    var testLocation: CGPoint?, testButtons = 0
    /// Stands still between two steps, so that a busy Mac doesn't matter.
    var testTime: Double?
    func testStep() {
        testTime = (testTime ?? ProcessInfo.processInfo.systemUptime)+1/30
        if timer != nil { look() }
    }
    #endif
}

/// The button in the row with the countdown. It is as large as `AdvicePlace.size` says.
struct AdviceButton: View {
    let state: Advisor.State
    let isAhead: Bool // in the opponent's turn
    let isChoosing: Bool // between cards that the game offers
    let scale: CGFloat
    var isPressed = false

    var body: some View {
        let s = scale, size = AdvicePlace.size(look, scale: s)
        Group {
            switch state {
            // Tells that there was a problem. The reason is in the popup.
            case .failed: line("exclamationmark.circle.fill", title, mark: Ink.coral)
            case _ where isChoosing: line("sparkles", title)
            case .idle: line("sparkles", title)
            case .waiting(let start, _):
                TimelineView(.periodic(from: start, by: 1)) { moment in
                    line(nil, "分析中 \(max(0, Int(moment.date.timeIntervalSince(start)+0.02))) 秒")
                }
            case .ready: line("sparkles", "看建议")
            case .left: line("arrow.clockwise", "重新分析")
            }
        }
        .font(.system(size: 11.5*s, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        .foregroundStyle(color)
        .frame(width: size.width, height: size.height)
        .background { if isFilled { shape.fill(Ink.foil) } else { shape.fill(Ink.gold.opacity(isQuiet ? 0.03 : 0.09)) } }
        .overlay { if !isFilled { shape.strokeBorder(isQuiet ? Ink.dim.opacity(0.4) : Ink.gold.opacity(0.75), lineWidth: max(1, s)) } }
        .brightness(isPressed ? -0.13 : 0)
        .contentShape(shape)
        .accessibilityElement(children: .combine).accessibilityAddTraits(isQuiet ? [] : .isButton)
    }
    private var look: AdvicePlace.Look { state.look(isAhead: isAhead, isChoosing: isChoosing) }
    private var title: String { isChoosing ? "帮我选" : isAhead ? "提前分析" : "AI 分析" }
    private var isFilled: Bool { look == .ready }
    private var isQuiet: Bool { look == .waiting }
    private var color: Color { isFilled ? Ink.bg : isQuiet ? Ink.dim : Ink.gold }
    private var shape: Capsule { Capsule(style: .circular) }

    private func line(_ icon: String?, _ text: String, mark: Color? = nil) -> some View {
        HStack(spacing: 3.5*scale) {
            if let icon {
                Image(systemName: icon).font(.system(size: 10*scale, weight: .semibold)).foregroundStyle(mark ?? color)
            }
            Text(text)
        }
    }
}

/// What to do in the turn, what to keep for the next, and what to look out for. Below that, what to go for
/// in the whole match, which can come later without moving the rest.
struct AdvicePopup: View {
    let advice: Advice?
    let isOld: Bool // the board has changed since
    let problem: String? // why there is nothing newer
    var plan: GamePlan? = nil
    var isBrief = false // only the most important lines of the plan
    let scale: CGFloat
    static let width: CGFloat = 253

    /// Follows the sidebar, like the lists of related cards.
    static func scale(beside s: CGFloat) -> CGFloat { min(1.35, max(0.92, s*1.1)) }

    var body: some View {
        let k = scale
        VStack(alignment: .leading, spacing: 0) {
            if let problem { AdviceProblem(reason: problem, scale: k).padding(.bottom, 9*k) }
            if let advice { turn(advice) }
            if let plan {
                if advice != nil { Rectangle().fill(Ink.gold.opacity(0.22)).frame(height: max(0.5, 0.8*k)).padding(.top, 11*k).padding(.bottom, 9*k) }
                match(plan)
            }
        }
        .padding(.horizontal, 13*k).padding(.vertical, 12*k)
        .frame(width: round(Self.width*k), alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .imperialFrame(scale: k*0.9, opacity: 0.98, unlocked: true) // the brighter edge
    }

    private func turn(_ advice: Advice) -> some View {
        let k = scale
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                heading("第 \(advice.turn) 回合")
                if isOld { mark("局面已变", Ink.coral) } else if advice.isAhead { mark("提前分析", Ink.dim) }
                Spacer(minLength: 8*k)
                // Costs that no longer hold don't need a remark.
                Text("共 \(advice.total) 费" + (isOld ? "" : advice.note.map { " · " + $0 } ?? ""))
                    .font(.system(size: 11.5*k, weight: .medium)).foregroundStyle(Ink.dim).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            }.padding(.bottom, 6*k)
            VStack(spacing: 5*k) {
                if let pick = advice.pick { AdvicePick(pick: pick, scale: k) }
                ForEach(advice.steps.indices, id: \.self) { AdviceStep(step: advice.steps[$0], scale: k) }
                if advice.steps.isEmpty { words(advice.pick == nil ? "不出牌，直接结束回合。" : "选完就结束回合。").frame(maxWidth: .infinity, alignment: .leading) }
            }
            section("第 \(advice.turn+1) 回合", advice.next)
            section("小心", advice.danger)
        }
    }
    /// With as much about the whole match as there is room for. The advice for the turn always stays.
    static func fitting(_ reading: Advisor.State.Reading, height: CGFloat, scale: CGFloat) -> AdvicePopup {
        func popup(_ plan: GamePlan?, isBrief: Bool = false) -> AdvicePopup {
            AdvicePopup(advice: reading.advice, isOld: reading.isOld, problem: reading.problem, plan: plan, isBrief: isBrief, scale: scale)
        }
        guard let plan = reading.plan else { return popup(nil) }
        for one in [popup(plan), popup(plan, isBrief: true)] where NSHostingView(rootView: one.fixedSize()).fittingSize.height <= height { return one }
        return reading.advice == nil ? popup(plan, isBrief: true) : popup(nil)
    }

    private func match(_ plan: GamePlan) -> some View {
        let k = scale
        return VStack(alignment: .leading, spacing: 4.5*k) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                heading(plan.name.map { "对手：\($0)" } ?? "对手的卡组还看不出")
                if plan.name != nil { mark(plan.trust.rawValue, plan.trust == .sure ? Ink.gold : Ink.dim) }
            }
            if !isBrief { row("它想", plan.aim) }
            row("打法", plan.plan)
            if !isBrief {
                row("要防", plan.threats.map { "\($0.card)：\($0.advice)" }.joined(separator: "\n"))
                row("留着", plan.keep)
            }
        }
    }
    @ViewBuilder private func row(_ title: String, _ text: String) -> some View {
        if !text.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 7*scale) {
                Text(title).font(.system(size: 11.5*scale, weight: .semibold)).foregroundStyle(Ink.gold.opacity(0.85)).fixedSize()
                Text(text).font(.system(size: 11.5*scale, weight: .medium)).foregroundStyle(Ink.text).lineSpacing(2.5*scale)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5*scale, weight: .bold)).foregroundStyle(Ink.gold).monospacedDigit().fixedSize()
    }
    private func mark(_ text: String, _ color: Color) -> some View {
        Text(text).font(.system(size: 10.5*scale, weight: .semibold)).foregroundStyle(color).fixedSize()
            .padding(.horizontal, 5*scale).padding(.vertical, 1.5*scale)
            .background(color.opacity(0.14), in: Capsule())
            .padding(.leading, 6*scale)
    }
    private func words(_ text: String) -> some View {
        Text(text).font(.system(size: 12*scale, weight: .medium)).foregroundStyle(Ink.text).lineSpacing(3*scale)
            .fixedSize(horizontal: false, vertical: true)
    }
    @ViewBuilder private func section(_ title: String, _ text: String) -> some View {
        if !text.isEmpty {
            heading(title).padding(.top, 11*scale).padding(.bottom, 4*scale)
            words(text)
        }
    }
}

/// The cost, the card and what comes out of it. A long result goes below the name.
private struct AdviceStep: View {
    let step: Advice.Step
    let scale: CGFloat

    var body: some View {
        let k = scale
        // The answers call our hero by class, name or weapon.
        let name = Text(step.action == .hero ? "我的英雄" : step.card).font(.system(size: 12.5*k, weight: .semibold)).foregroundStyle(Ink.text)
        let result = Text((step.aim.map { "对\($0)，" } ?? "") + step.effect).font(.system(size: 11.5*k)).foregroundStyle(Ink.dim)
        HStack(spacing: 7*k) {
            bubble
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    name.lineLimit(1)
                    Spacer(minLength: 8*k)
                    result.lineLimit(1)
                }.fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 1.5*k) {
                    name.lineLimit(1).minimumScaleFactor(0.8)
                    result.fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 6*k).padding(.vertical, 4*k)
        .frame(minHeight: 28*k)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 4*k, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// Attacks and locations cost nothing, so they say what they are instead.
    @ViewBuilder private var bubble: some View {
        switch step.action {
        case .play, .power: disc(String(step.cost), Color(hex: 0xc1e4ff), [Color(hex: 0x27446a), Color(hex: 0x1b2d46)], Color(hex: 0x6198c4))
        case .minion, .hero: disc("攻", Color(hex: 0xf6cdb9), [Color(hex: 0x5c3229), Color(hex: 0x3b221e)], Ink.coral)
        case .location: disc("用", Color(hex: 0xc9efe3), [Color(hex: 0x28504a), Color(hex: 0x1b3733)], Ink.aqua)
        }
    }
    private func disc(_ text: String, _ color: Color, _ fill: [Color], _ rim: Color) -> some View {
        Text(text).font(.system(size: (Int(text) == nil ? 11 : text.count > 1 ? 11.3 : 13)*scale, weight: .bold, design: .rounded))
            .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
            .frame(width: 21*scale, height: 21*scale)
            .background(LinearGradient(colors: fill, startPoint: .top, endPoint: .bottom), in: Circle())
            .overlay(Circle().strokeBorder(rim.opacity(0.45), lineWidth: 0.7*scale))
    }
}

/// What to choose comes first, and stands out because the game waits for it.
private struct AdvicePick: View {
    let pick: Advice.Pick
    let scale: CGFloat
    var body: some View {
        let k = scale
        HStack(spacing: 7*k) {
            Text("选").font(.system(size: 11*k, weight: .bold, design: .rounded)).foregroundStyle(Ink.bg)
                .frame(width: 21*k, height: 21*k).background(Ink.foil, in: Circle())
            VStack(alignment: .leading, spacing: 1.5*k) {
                Text(pick.name).font(.system(size: 13*k, weight: .bold)).foregroundStyle(Ink.gold).lineLimit(1).minimumScaleFactor(0.8)
                if !pick.reason.isEmpty {
                    Text(pick.reason).font(.system(size: 11.5*k)).foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 6*k).padding(.vertical, 5*k)
        .frame(minHeight: 28*k)
        .background(Ink.gold.opacity(0.10), in: RoundedRectangle(cornerRadius: 4*k, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 4*k, style: .continuous).strokeBorder(Ink.gold.opacity(0.45), lineWidth: max(1, k*0.8)))
        .accessibilityElement(children: .combine)
    }
}

/// Why there is no advice, in one sentence.
private struct AdviceProblem: View {
    let reason: String
    let scale: CGFloat
    var body: some View {
        let k = scale
        HStack(alignment: .firstTextBaseline, spacing: 6*k) {
            Image(systemName: "exclamationmark.circle.fill").font(.system(size: 12*k, weight: .semibold)).foregroundStyle(Ink.coral)
            Text(reason).font(.system(size: 12*k, weight: .medium)).foregroundStyle(Ink.text).lineSpacing(3*k)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The same, with nothing else to show.
struct AdviceFailure: View {
    let reason: String
    let scale: CGFloat
    var body: some View {
        let k = scale
        AdviceProblem(reason: reason, scale: k)
        .padding(.horizontal, 12*k).padding(.vertical, 10*k)
        .frame(width: round(215*k), alignment: .leading)
        .imperialFrame(scale: k*0.9, opacity: 0.98, unlocked: true) // the brighter edge
        .accessibilityElement(children: .combine)
    }
}
