import SwiftUI

/// The time left for the turn being played. Only this row redraws every second.
struct TurnBar: View {
    let clock: TurnClock?
    let match: MatchOutcome
    let format: PanelFormat

    var body: some View {
        if let clock {
            let end = clock.end(near: .now)
            // Tick when the whole seconds change, however long the turn is.
            TimelineView(.periodic(from: end.addingTimeInterval(-ceil(clock.length) - 1), by: 1)) { moment in
                row(clock.mine, left: end.timeIntervalSince(moment.date), of: clock.length)
            }
        } else if match == .playing {
            row(nil, left: nil, of: 1)
        } else {
            // The preview shows how a turn begins.
            row(true, left: 75, of: 75)
        }
    }

    /// All of the same width, because the button of the advice also stays beside them between two turns.
    static func title(_ mine: Bool?) -> String { mine.map { $0 ? "我的回合" : "对手回合" } ?? "等待开始" }

    private func row(_ mine: Bool?, left: TimeInterval?, of length: TimeInterval) -> some View {
        let s = format.scale
        let seconds = left.map { max(0, Int(($0 - 0.02).rounded(.up))) }
        // The game lights its fuse for the last twenty seconds.
        let hurry = mine == true && (seconds ?? 99) <= 20
        let tint = hurry ? Ink.coral : mine == true ? Ink.aqua : Ink.dim
        let share = left.map { max(0, min(1, $0 / length)) } ?? 0
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(Self.title(mine))
                    .font(.system(size: 11.5 * s, weight: .semibold))
                    .foregroundStyle(hurry ? Ink.coral : mine == true ? Ink.text : Ink.dim)
                Spacer(minLength: 4 * s)
                if let seconds {
                    Text(String(format: "%d:%02d", seconds / 60, seconds % 60))
                        .font(.system(size: 17 * s, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(tint)
                }
            }.frame(height: format.timer - 6 * s)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.09))
                Capsule().fill(tint).frame(width: format.lineWidth * share)
            }.frame(height: 3 * s)
            Spacer(minLength: 0)
        }
        .frame(width: format.lineWidth, height: format.timer)
        .accessibilityElement(children: .combine)
    }
}

/// What each side can do to the other hero now, and whether that is enough.
struct DamageRows: View {
    let lethal: Lethal
    let format: PanelFormat
    // Widths at the usual size. The verdict gets the rest.
    static let title: CGFloat = 48, sum: CGFloat = 92

    var body: some View {
        VStack(spacing: 0) {
            row("打对面", lethal.ours, isOurs: true)
            row("对面打你", lethal.theirs, isOurs: false)
        }
        .font(.system(size: 11.5 * format.scale, weight: .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        .frame(width: format.lineWidth)
    }

    /// Without a line, the row only keeps its place.
    private func row(_ title: String, _ line: Lethal.Line?, isOurs: Bool) -> some View {
        let s = format.scale
        let alarm = isOurs ? Ink.gold : Ink.coral
        let sure = line?.note == .enough
        let verdict = line.map { Self.verdict($0.note, isOurs: isOurs) }
        return HStack(spacing: 0) {
            Text(title).foregroundStyle(sure ? alarm : line == nil ? Ink.dim : Ink.text)
                .frame(width: Self.title * s, alignment: .leading)
            Group {
                if let line {
                    let quiet = sure ? alarm : Ink.dim
                    Text("""
                        \(Text(isOurs ? "至少 " : "").foregroundStyle(quiet))\
                        \(Text("\(line.damage)").fontWeight(.bold).foregroundStyle(sure ? alarm : Ink.text))\
                        \(Text(" ／ \(line.health) 血").foregroundStyle(quiet))
                        """)
                } else {
                    Text("—").foregroundStyle(Ink.dim)
                }
            }.frame(width: Self.sum * s, alignment: .trailing)
            Spacer(minLength: 5 * s)
            Text(verdict?.text ?? "").fontWeight(sure ? .bold : .medium)
                .foregroundStyle(verdict?.isAlarm == true ? alarm : Ink.dim)
        }
        .frame(height: format.damage)
        .accessibilityElement(children: .combine)
    }

    static func verdict(_ note: Lethal.Note, isOurs: Bool) -> (text: String, isAlarm: Bool) {
        switch note {
        case .short(let missing): return ("还差 \(missing)", false)
        case .enough: return (isOurs ? "能斩杀" : "会被打死", true)
        case .secret: return (isOurs ? "够了·有奥秘" : "有奥秘", true)
        case .taunt: return ("有嘲讽挡着", true)
        case .unsure: return (isOurs ? "够了·不保险" : "不一定死", true)
        case .none: return ("", false)
        }
    }
}

/// How the deck in use has done on the ladder, as on the statistics page. All decks count if this one wasn't recognised.
struct DeckRecord: View {
    let title: String
    let tally: Tally
    let format: PanelFormat

    var body: some View {
        let s = format.scale
        HStack(spacing: 5 * s) {
            Text(title).foregroundStyle(Ink.dim)
            Text(tally.games == 0 ? "暂无" : tally.percent).fontWeight(.bold)
                .foregroundStyle(tally.isSmall ? Ink.dim : Ink.gold)
            Spacer(minLength: 2 * s)
            HStack(spacing: 0) {
                Text("\(tally.wins)胜").foregroundStyle(Ink.aqua)
                Text("/").foregroundStyle(Ink.dim)
                Text("\(tally.losses)负").foregroundStyle(Ink.coral)
                if tally.ties > 0 { Text("/\(tally.ties)平").foregroundStyle(Ink.dim) }
            }
        }
        .font(.system(size: 11.5 * s, weight: .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
        .frame(width: format.lineWidth, height: format.record)
        .accessibilityElement(children: .combine)
    }
}
