import Foundation

struct OpponentLayout {
    let format: PanelFormat
    var scale: CGFloat { format.scale }
    let width, height, top, noteY, footerY: CGFloat
    let slots: [DeckLayout.Slot]
    /// What the hidden secrets can be, above the cards already played.
    let secrets: [DeckLayout.Slot]
    let guess: SecretGuess?
    let note: String?
    let footer: String
    let data: MatchSnapshot
    static let secretRow: CGFloat = 34 // two lines of text

    init(_ match: Match, format f: PanelFormat, unlocked: Bool, guess: SecretGuess? = nil) {
        data = match.data
        format = f
        width = f.width
        self.guess = guess
        let plays = match.data.plays
        let minRow = 32*f.scale
        let bottom = f.footer + f.inset
        let line = Self.secretRow*f.scale
        // Even a tiny window keeps the latest play in view.
        let most = max(1,Int((f.height-f.top-f.recent-f.gap-bottom-minRow)/line))
        secrets = (guess?.lines(most) ?? []).enumerated().map { i, row in
            DeckLayout.Slot(card:row.card,count:nil,turn:nil,rect:f.line(y:f.top+f.recent+CGFloat(i)*line,height:line),
                            fontScale:f.scale,hint:row.hint,isOut:row.isOut)
        }
        let begin = f.top + (guess == nil ? 0 : f.recent + CGFloat(secrets.count)*line + f.gap)
        top = begin
        let room = f.height - top - bottom
        let clipped = CGFloat(plays.count)*minRow > room
        let space = room - (clipped ? f.note : 0)
        let count = clipped ? max(0,Int(space/minRow)) : plays.count
        let row = min(f.row,space/CGFloat(max(count,1)))
        slots = plays.suffix(count).reversed().enumerated().map { i, play in
            let rect = f.line(y:begin+CGFloat(i)*row,height:row)
            return DeckLayout.Slot(card:play.card,count:nil,turn:play.turn,rect:rect,fontScale:f.scale,created:play.created == true)
        }
        note = clipped ? "最近 \(count) 张  ·  共 \(plays.count) 张" : nil
        noteY = top + (plays.isEmpty ? f.empty : CGFloat(count)*row)
        footer = f.preview ? (unlocked ? "拖动调整位置" : "浮窗预览") :
            (unlocked ? "⌃⌥L 锁定位置" : "对手牌库  \(data.theirDeckCount) 张")
        height = min(f.height,ceil(noteY+(clipped ? f.note : 0)+bottom))
        footerY = height-bottom
    }

    /// Everything that shows a card when the pointer rests on it.
    var all: [DeckLayout.Slot] { secrets+slots }
}
