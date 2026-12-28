import SwiftUI
import AppKit

struct InventoryMotion {
    let draw: Draw
    let source: CGRect
    let scale: CGFloat
}

/// Compare just the appended event suffix. Hiding the game clears the baseline,
/// so returning to the game or opening a history entry can't replay old draws.
struct LiveChanges {
    private var previous: (DeckLayout, CGRect)?
    private var announced: String?

    mutating func suspend() { previous = nil }

    mutating func advance(_ next: DeckLayout, frame: CGRect, now: Date = .now) -> (announcement: Bool, motions: [InventoryMotion]) {
        let m = next.match
        let age = now.timeIntervalSince(m.time)
        let key = m.id + (m.usedFallback == true ? "-manual" : "-auto")
        let show = m.deck != nil && announced != key && age >= -3 && age < 25 && m.data.outcome == .playing
        if show { announced = key }
        defer { previous = (next,frame) }
        guard let (prior, screen) = previous, prior.match.id == m.id, m.data.outcome == .playing,
              prior.match.deck?.code == m.deck?.code, let before = prior.match.data.trackedDraws,
              let after = m.data.trackedDraws, after.count > before.count, after.starts(with: before)
        else { return (show, []) }
        let changes = after.dropFirst(before.count).map { draw in
            let slot = prior.source(draw.card)
            let rect = slot.map { prior.screenFrame($0, in: screen) }
                ?? CGRect(x:screen.minX+prior.format.inset,y:screen.maxY-prior.top-prior.format.row,width:prior.format.lineWidth,height:prior.format.row)
            return InventoryMotion(draw:draw, source:rect, scale:slot?.fontScale ?? prior.scale)
        }
        return (show,changes)
    }
}

private struct DeckNotice: View {
    let deck: Deck
    let fallback: Bool
    var body: some View {
        let color = fallback ? Ink.gold : Ink.aqua
        HStack(spacing: 7) {
            Image(systemName:fallback ? "doc.on.clipboard" : "checkmark.circle.fill").foregroundStyle(color)
            Text(fallback ? "备用套牌" : "已自动识别").foregroundStyle(color)
            Text("·").foregroundStyle(Ink.dim)
            Text(deck.name).lineLimit(1).truncationMode(.tail)
            Text("·").foregroundStyle(Ink.dim)
            Text("\(deck.cards.values.reduce(0,+)) 张").monospacedDigit().fixedSize()
        }.font(.system(size:13,weight:.semibold)).foregroundStyle(Ink.text)
            .padding(.horizontal,15).frame(height:38)
            .imperialFrame(scale:1,opacity:0.98,unlocked:false)
    }
}

final class MatchEffects {
    private var changes = LiveChanges()
    private var activeGame: String?
    private var banner: PopoverPanel?
    private var flying: PopoverPanel?
    private var queue = [InventoryMotion]()

    func suspend() {
        changes.suspend()
        activeGame = nil
        banner?.orderOut(nil)
        banner = nil
        cancelMotion()
    }
    private func cancelMotion() {
        flying?.orderOut(nil)
        flying = nil
        queue.removeAll()
    }
    func display(_ layout: DeckLayout, frame: CGRect, area: CGRect, animate: Bool) {
        let match = layout.match
        if activeGame != match.id { suspend(); activeGame = match.id }
        let delta = changes.advance(layout,frame:frame)
        if delta.announcement, let deck = match.deck {
            show(deck, fallback:match.usedFallback == true, frame:frame, area:area)
        }
        if !animate { cancelMotion(); return }
        queue.append(contentsOf:delta.motions)
        playNext()
    }
    private func show(_ deck: Deck, fallback: Bool, frame: CGRect, area: CGRect) {
        banner?.orderOut(nil)
        let p = PopoverPanel("套牌识别")
        banner = p
        p.show(DeckNotice(deck:deck, fallback:fallback).frame(maxWidth:min(410,area.width - 16))) { size in
            let x = max(area.minX+4,min(frame.maxX-size.width,area.maxX-size.width-4))
            let y = min(area.maxY-size.height-7,frame.maxY+8)
            return CGPoint(x:round(x),y:round(y))
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+1.85) { [weak self,weak p] in
            guard let self,let p,self.banner === p else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.20
                p.animator().alphaValue = 0
            } completionHandler: { [weak self,weak p] in
                guard let self,let p,self.banner === p else { return }
                p.orderOut(nil)
                self.banner = nil
            }
        }
    }
    private func playNext() {
        guard flying == nil, !queue.isEmpty else { return }
        let motion = queue.removeFirst()
        let p = PopoverPanel("抽牌")
        flying = p
        let row = CardLine(card:motion.draw.card,count:1,scale:motion.scale,showHelp:false,illustrated:false)
            .frame(width:motion.source.width,height:max(22*motion.scale,motion.source.height))
            .background(Ink.rail,in:RoundedRectangle(cornerRadius:6))
        p.show(row) { size in CGPoint(x:motion.source.minX,y:motion.source.midY - size.height/2) }
        let end = p.frame.offsetBy(dx: -max(110, 171*motion.scale), dy:0)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.8
            ctx.timingFunction = CAMediaTimingFunction(controlPoints:0.18,0.44,0.49,1.0)
            p.animator().setFrame(end,display:true)
            p.animator().alphaValue = 0
        } completionHandler: { [weak self,weak p] in
            guard let self,let p,self.flying === p else { return }
            p.orderOut(nil)
            self.flying = nil
            self.playNext()
        }
    }
}
