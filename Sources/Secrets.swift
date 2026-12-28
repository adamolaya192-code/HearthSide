import Foundation

/// What sets a secret off, read from its Chinese text.
struct SecretRule: Equatable {
    let cue: SecretCue?
    let hint: String // from our point of view, e.g. 你施放法术时
    let needsRoom: Bool
    let needsPrey: Bool
    /// Whether it always goes off on its cue, so that silence rules it out. Some
    /// texts have conditions that the log doesn't settle.
    let isSure: Bool

    private static let cues: [(pattern: String, cue: SecretCue, hint: String)] = [
        ("[在当]你的对手使用一张随从牌[后时]", .minion, "你使用随从后"),
        ("[在当]你的对手施放一个法术时", .spell, "你施放法术时"),
        ("[在当]你的对手施放一个法术后", .spell, "你施放法术后"),
        ("[在当]你的英雄受到攻击[后时]?", .attackedHero, "你攻击对手英雄时"),
        ("当(一个友方|你的)随从受到攻击时", .attackedMinion, "你攻击对手随从时"),
        ("当一个敌方随从攻击时", .minionAttacked, "你的随从攻击时"),
        ("[在当]你的对手在一回合中使用三张牌后", .thirdCard, "你一回合用三张牌后"),
        ("当一个友方随从在被使用的下一回合死亡时", .lateDeath, "上回合出的随从死亡时"),
        ("在(对手的|你对手的)回合结束时", .turnEnd, "你的回合结束时")
    ]

    init(_ text: String) {
        let plain = text.filter { !$0.isWhitespace }.replacingOccurrences(of: "奥秘：", with: "")
        let parts = plain.split(separator: "，", maxSplits: 1).map(String.init)
        let match = parts.count < 2 ? nil : Self.cues.first {
            parts[0].range(of: "^" + $0.pattern + "$", options: .regularExpression) != nil
        }
        let effect = parts.last ?? ""
        cue = match?.cue
        hint = match?.hint ?? "条件见卡面"
        needsRoom = effect.contains("召唤")
        needsPrey = effect.range(of: "敌方随从|其生命值最高的随从", options: .regularExpression) != nil
        isSure = match != nil && effect.range(of: "如果|手牌中|你的手牌|抽|发现", options: .regularExpression) == nil
    }

    func isRuledOut(by quiet: Set<QuietCue>) -> Bool {
        isSure && quiet.contains { $0.cue == cue && ($0.room || !needsRoom) && ($0.prey || !needsPrey) }
    }
}

/// Everything that the opponent's hidden secrets can still be.
struct SecretGuess: Equatable {
    struct Row: Equatable {
        let card: Card
        let hint: String
        var isOut = false // ruled out, but still shown
    }
    let count: Int // secrets up
    let rows: [Row] // what they can be
    let all: [Row] // the same, with what is ruled out in its place
    let ruledOut: Int // cards of the same classes that they can't be

    var summary: String {
        if rows.isEmpty { return "不在标准奥秘中" }
        return "\(rows.count) 种可能" + (ruledOut == 0 ? "" : " · 已排除 \(ruledOut)")
    }

    /// Nil without any secret.
    init?(_ secrets: [HiddenSecret]?, pool: (String) -> [(card: Card, text: String)]) {
        guard let secrets, !secrets.isEmpty else { return nil }
        count = secrets.count
        var cards: [Card: SecretRule] = [:]
        var order: [Card] = []
        let options: [Set<Card>] = secrets.map { secret in
            if let card = secret.card {
                if cards[card] == nil { order.append(card) }
                cards[card] = SecretRule(pool(secret.heroClass).first { $0.card.id == card.id }?.text ?? "")
                return [card]
            }
            // Reprints have several IDs, but one name.
            let names = Set(pool(secret.heroClass).filter { secret.others.contains($0.card.id) }.map(\.card.name))
            return Set(pool(secret.heroClass).compactMap { card, text in
                let rule = SecretRule(text)
                if cards[card] == nil { order.append(card) }
                cards[card] = rule
                return names.contains(card.name) || secret.others.contains(card.id) || rule.isRuledOut(by: secret.quiet) ? nil : card
            })
        }
        // A secret from outside the pool explains itself by leaving no option.
        let open = options.filter { !$0.isEmpty }
        let possible = Set(open.indices.flatMap { i in
            open[i].filter { card in Self.fits(open.indices.filter { $0 != i }.map { open[$0] }, without: [card]) }
        })
        let rank = Dictionary(uniqueKeysWithValues: SecretCue.allCases.enumerated().map { ($1, $0) })
        all = order.enumerated()
            .sorted { a, b in
                let x = cards[a.element]!.cue.flatMap { rank[$0] } ?? .max, y = cards[b.element]!.cue.flatMap { rank[$0] } ?? .max
                return x == y ? a.offset < b.offset : x < y
            }.map { Row(card: $0.element, hint: cards[$0.element]!.hint, isOut: !possible.contains($0.element)) }
        rows = all.filter { !$0.isOut }
        ruledOut = order.count - rows.count
    }

    /// The first lines to show if there is space for `most`. What is ruled out goes first.
    func lines(_ most: Int) -> [Row] {
        var spare = max(0, most-rows.count)
        return Array(all.filter { row in
            if row.isOut { spare -= 1 }
            return !row.isOut || spare >= 0
        }.prefix(most))
    }

    /// Nobody can have the same secret up twice, so each needs a card of its own.
    private static func fits(_ rest: [Set<Card>], without used: Set<Card>) -> Bool {
        guard let next = rest.min(by: { $0.subtracting(used).count < $1.subtracting(used).count }) else { return true }
        var others = rest
        others.remove(at: rest.firstIndex(of: next)!)
        return next.subtracting(used).contains { fits(others, without: used.union([$0])) }
    }
}
