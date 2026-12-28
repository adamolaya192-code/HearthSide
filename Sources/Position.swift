import Foundation

extension Card {
    /// The log has nothing but an ID for cards that are missing from the table.
    var shownName: String { dbfId == 0 ? Card.unlisted.name : name }
}

private extension CardDetails {
    func line(_ card: Card) -> String {
        (card.dbfId == 0 ? "" : lookup(card)?.text ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    }
}
private extension String {
    func has(_ pattern: String) -> Bool { range(of: pattern, options: .regularExpression) != nil }
}

extension Position.Effect {
    /// Nothing but numbers and keywords, which the log has counted already.
    private static let counted = "在本回合中|你的英雄|拥有|获得|额外|攻击力|生命值|属性值|护甲值|法力值消耗|法术伤害|和|提高|提升|降低|减少|增加|翻倍|互换|变为"
        + "|嘲讽|圣盾|超级风怒|风怒|吸血|剧毒|复生|扰魔|突袭|冲锋|免疫|潜行|休眠|\\d+回合后唤醒|\\d+|点|[-+/（）()，。、,. ]"

    /// What it does, in the words of the game. Nil if that isn't known, or shows in the numbers anyway.
    /// `owner` has the effect, unless that is a player.
    func words(on owner: Card?, details: CardDetails) -> String? {
        let text = details.line(card)
        if card.id == "GBL_999e" { return "回合结束时会被弃掉" } // only has an English text
        let isPlain = !text.isEmpty && text.replacingOccurrences(of: Self.counted, with: "", options: .regularExpression).isEmpty
        // Costs may also change for cards that are still in the deck.
        if isPlain, owner != nil || !text.contains("法力值消耗") { return nil }
        if owner != nil, text.has("，获得 ?\\+\\d+/\\+\\d+。$") { return nil }
        // Some are only there for the game itself, or to show something.
        guard card.shownName.has("\\p{Han}"), !text.has("提示|拼装而成") else { return nil }
        if text.has("\\p{Han}"), !text.contains("X"), !isPlain {
            return "\(card.shownName)：" + text + (text.has("\\d+回合后") ? "（从生效那时算起）" : "")
        }
        // Some have no text of their own, or one with a gap. Then the card that did it tells more.
        guard let source, source.dbfId != 0, source != owner else { return nil }
        let origin = details.line(source)
        return origin.isEmpty ? nil : "「\(source.shownName)」留下的效果，那张牌的说明是：" + origin
    }
}

extension Position {
    /// Some cards cost less for what happened in the same turn. In the log, that
    /// lasts until our next turn begins, so it has to be left out when looking ahead.
    func expected(_ details: CardDetails) -> Position {
        guard isAhead else { return self }
        var new = self
        for i in new.hand.indices where Self.isFleeting(details.line(hand[i].card)) { new.hand[i].cost = hand[i].card.cost }
        return new
    }
    static func isFleeting(_ text: String) -> Bool {
        text.has("本回合[^。]*(本牌|这张牌|该牌)的法力值消耗(便|为)|本回合[^。]*则(本牌的)?法力值消耗为")
    }
    /// Whether a card that was played goes on working for the rest of the match.
    static func isLasting(_ text: String) -> Bool {
        text.has("在本局对战(中|的剩余时间内)，") && !text.has("本牌的法力值消耗|在本局对战中，(如果|(你|友方角色)?每(?!当))")
    }

    /// The whole position for Codex, about 1500 characters. `data` has the cards that were played and
    /// those left in the deck. `lethal` is what the app has added up, and `plan` what was said about the whole
    /// match before. Whatever could tell who is playing stays out.
    func text(_ data: MatchSnapshot, knowsDeck: Bool, details: CardDetails, lethal: Lethal? = nil, plan: String? = nil) -> String {
        func effect(_ card: Card) -> String {
            guard card.dbfId != 0 else { return "新卡，效果未知" }
            let text = details.line(card)
            return text.isEmpty ? "无特效" : text
        }
        /// The text of a quest only names the reward.
        func secrets(_ side: Side, name: (Card?) -> String) -> String {
            var told: Set<Int> = []
            return side.secrets.indices.map { i in
                let card = side.secrets[i], quest = side.quests.flatMap { $0.indices.contains(i) ? $0[i] : nil }
                var text = name(card)
                if let quest { text += "（进度 \(quest.done)/\(quest.total)）" }
                if let card { text += "：" + effect(card) }
                if let reward = quest?.reward, told.insert(reward.dbfId).inserted, !details.line(reward).isEmpty {
                    text += "（奖励是「\(reward.shownName)」，\(reward.cost) 费：\(effect(reward))）"
                }
                return text
            }.joined(separator: "；")
        }
        func extras(_ effects: [Effect], on card: Card) -> String {
            let words = effects.compactMap { $0.words(on: card, details: details) }
            return words.isEmpty ? "" : "【附加效果 " + tally(words).joined(separator: "；") + "】"
        }
        /// Everything once, with how often it is there.
        func tally(_ all: [String]) -> [String] {
            var seen: [String] = []
            for one in all where !seen.contains(one) { seen.append(one) }
            return seen.map { one in
                let count = all.filter { $0 == one }.count
                return one + (count > 1 ? "（×\(count)）" : "")
            }
        }
        func heroClass(_ id: String) -> String { id == "SHAMAN" ? "萨满" : HeroClass.name(id) ?? "未知职业" }
        func notes(_ all: [String?]) -> String {
            let all = all.compactMap { $0 }
            return all.isEmpty ? "" : "（" + all.joined(separator: "，") + "）"
        }
        func state(_ side: Side) -> String { side.marks.isEmpty ? "" : "（" + side.marks.joined(separator: "、") + "）" }
        func list(_ title: String, _ rows: [String]) -> [String] { rows.isEmpty ? [title + "无"] : [title] + rows.map { "- " + $0 } }
        func names(_ cards: [String]) -> String { cards.isEmpty ? "无" : cards.joined(separator: "，") }

        func held(_ e: Held, hasCost: Bool = true, isInHand: Bool = false) -> String {
            let unit = [1: "点生命值", 2: "点护甲", 3: "份残骸"][e.price]
            // The printed number is where the count starts.
            var text = e.counter > 0 ? effect(e.card).replacingOccurrences(of: "施放\\d+个法术以变为", with: "再施放\(e.counter)个法术就变为", options: .regularExpression) : effect(e.card)
            text = Self.current(text, of: e)
            // One that isn't split by the time it is in our hand has been put together.
            let isWhole = isInHand && e.half == nil && text.hasPrefix("裂变")
            if isWhole { text = String(text.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
            let part = e.half.map { half in half.other == nil ? "只有半张，拼不回去" : isLeft(e) ? "左半张" : "右半张" }
            return e.card.shownName + notes([
                isWhole ? "已经拼回完整的一张" : part,
                hasCost ? "\(e.cost) " + (unit ?? "费") : nil,
                hasCost && e.card.dbfId != 0 && e.cost != e.card.cost ? "原价 \(e.card.cost) 费" : nil,
                e.kind == "MINION" ? "随从 \(e.attack)/\(e.health)" : e.kind == "WEAPON" ? "武器 \(e.attack)/\(e.health)" : nil,
                e.spellDamage > 0 && e.kind == "SPELL" ? "这张牌法术伤害 +\(e.spellDamage)" : nil,
                e.isLocked ? "锁住了，" + (e.lock.map { effect($0).trimmingCharacters(in: ["。"]) } ?? "现在不能用") : nil
            ]) + "：" + text + extras(e.effects, on: e.card)
        }
        func unit(_ e: Unit, isOurs: Bool) -> String {
            let effect = (e.isSilenced ? "已被沉默，没有效果" : effect(e.card)) + extras(e.effects, on: e.card)
            if e.isLocation { return "地标 \(e.card.shownName)（耐久 \(e.health)）" + (isOurs && !e.isReady ? "（冷却中）" : "") + "：" + effect }
            let ready = !isOurs || !e.isReady ? "" : e.onlyMinions ? "（只能攻击随从）" : "（可攻击）"
            return ([e.card.shownName, "\(e.attack)/\(e.health)"] + e.marks).joined(separator: " ") + ready + "：" + effect
        }
        func weapon(_ side: Side, _ owner: String) -> [String] {
            side.weapon.map { ["\(owner)的武器：\($0.card.shownName) \($0.attack)/\($0.durability)：" + effect($0.card)] } ?? []
        }

        var lines = ["你是\(heroClass(data.ownClass ?? ""))（玩家），对手是\(heroClass(data.opponentClass))。"
                     + (isAhead ? "现在还是对手的回合。下面是照眼前的场面推算的，玩家下一个回合（第 \(turn) 个回合）开始时的局面。对手可能还会行动，对手回合结束时的效果也还没触发。玩家还会抽一张牌，不知道是什么，没有算在手牌里。"
                        : "现在是玩家的第 \(turn) 个回合，" + (hasActed ? "本回合已经行动过，下面是现在的局面。" : "刚抽完牌，还没行动。"))]
        let remains = data.ownClass == "DEATHKNIGHT" ? "，残骸 \(corpses) 份" : "" // the log counts them for every class
        lines.append("玩家：\(mine.health) 血\(state(mine))，可用法力 \(mana)，下回合法力 \(mine.nextMana)\(remains)。"
                     + "对手：\(theirs.health) 血\(state(theirs))，手牌 \(data.theirHandCount) 张，牌库 \(data.theirDeckCount) 张，下回合法力 \(theirs.nextMana)。")
        for power in mine.powers {
            lines.append("玩家的英雄技能（\(power.cost) 费，\(power.isUsed ? "本回合已经用过" : "本回合可用")）：" + effect(power.card))
        }
        if isFirstMinionCheaper { lines.append("注意：手牌里随从的费用已经算了这个减费，但每回合只有先使用的第一个随从能减。") }
        if spellDamage > 0 { lines.append("玩家的所有法术伤害 +\(spellDamage)。") }
        if let lethal { lines += sums(lethal) }
        if let choice {
            let source = choice.source.map { card in
                let text = details.line(card)
                return "正在结算「\(card.shownName)」" + (text.isEmpty ? "" : "（说明：\(text)）") + "，它的费用和选择之前的效果都已经算进局面。"
            }
            lines.append((source ?? "") + "玩家现在必须先从下面选 1 个\(choice.isTarget ? "目标" : "")，选完才能做别的：")
            for (i, one) in choice.options.enumerated() {
                // Some are only an effect to choose, which costs nothing and never gets to our hand.
                let isEffect = one.cost == 0 && details.lookup(one.card)?.set == nil
                let owner = choice.isTarget ? (choice.foes.contains(one.entityID) ? "对手的" : "玩家的") + (one.kind == "HERO" ? "英雄" : "") : ""
                lines.append("\(i+1). " + owner + held(one, hasCost: !choice.isTarget && !isEffect))
            }
        }

        // What still works, although it isn't on the board. The names are taken out of the cards below.
        let own = data.ownPlays ?? []
        func lasting(_ who: String, _ side: Side, _ plays: [Card]) -> [String] {
            // By the time of our turn, theirs is over.
            let effects = side.effects.filter { !(isAhead && who == "对手" && details.line($0.card).contains("本回合")) }
            // Codex counted the effect of a minion twice when it was listed here without a word about that.
            let told = effects.compactMap { e in e.words(on: nil, details: details).map { (words: $0, minion: e.isFromBoard ? e.source?.shownName : nil) } }
            var rows: [String] = []
            for one in told where !rows.contains(one.words) { rows.append(one.words) }
            let now = rows.map { words in
                let same = told.filter { $0.words == words }, minion = same.lazy.compactMap(\.minion).first
                guard let minion else { return tally(same.map(\.words))[0] }
                return words + (same.count == 1 ? "（就是场上「\(minion)」的效果，只算一次）" : "（共 \(same.count) 份，场上「\(minion)」的已经算在内）")
            }
            let shown = Set(effects.compactMap(\.source?.name))
            let cards = tally(plays.filter { !shown.contains($0.name) && Self.isLasting(details.line($0)) }.map { $0.shownName + "：" + effect($0) })
            return (now.isEmpty ? [] : list("\(who)身上正在生效的效果（「你」指\(who)，手牌的费用已经算过）：", now))
                + (cards.isEmpty ? [] : list("\(who)打出过这些影响整局的牌，说明里「在本局对战」的部分一般还有效：", cards))
        }
        lines += lasting("玩家", mine, own.map(\.card)) + lasting("对手", theirs, data.plays.map(\.card))
        lines += room(for: data, details)
        lines += list("玩家手牌（从左到右）：", hand.map { held($0, isInHand: true) })
        lines += pairs(details)
        lines += list("玩家场上：", mine.board.map { unit($0, isOurs: true) })
        lines += weapon(mine, "玩家")
        if mine.attack > 0 { lines.append("玩家的英雄攻击力 \(mine.attack)" + (mine.isReady ? "（可攻击）" : "（本回合不能再攻击）")) }
        if !mine.secrets.isEmpty {
            lines.append("玩家的奥秘或任务：" + secrets(mine) { $0.map { $0.shownName } ?? "未知" })
        }
        lines += list("对手场上：", theirs.board.map { unit($0, isOurs: false) })
        lines += weapon(theirs, "对手")
        if !theirs.secrets.isEmpty {
            lines.append("对手的奥秘或任务：" + secrets(theirs) { $0.map { "已公开的" + $0.shownName } ?? "一个没有翻开的，不知道是哪张" })
        }
        lines += theirs.powers.map { "对手的英雄技能：" + effect($0.card) }

        let empty = [("玩家", data.myDeckCount), ("对手", data.theirDeckCount)].filter { $0.1 == 0 }.map(\.0)
        if !empty.isEmpty { lines.append(empty.joined(separator: "和") + "的牌库已经空了，之后每次抽牌都会受到疲劳伤害，而且一次比一次多。") }

        // The log counts the deck as well. Say so if the list doesn't add up.
        let left = data.remaining.sorted { ($0.key.cost, $0.key.dbfId) < ($1.key.cost, $1.key.dbfId) }
        let listed = left.reduce(0) { $0 + $1.value }
        if !knowsDeck {
            lines.append("玩家牌库剩余：\(data.myDeckCount) 张，不知道是哪些")
        } else {
            lines += list("玩家牌库剩余" + (listed + data.unknown == data.myDeckCount ? " \(data.myDeckCount) 张：" : "：（实际 \(data.myDeckCount) 张，下面可能多列或少列）"),
                          left.map { card, count in
                              card.shownName + (card.dbfId == 0 ? " ×\(count)" : "（\(card.cost) 费）×\(count)") + "：" + effect(card)
                          } + (data.unknown > 0 ? ["另有 \(data.unknown) 张没有认出"] : []))
        }
        lines.append("玩家本局已打出：" + names(own.map { $0.card.shownName }))
        if hasActed { lines.append("其中本回合打出：" + names(own.filter { $0.turn == data.turn }.map { $0.card.shownName })) }
        lines += rival(data, details) + [plan].compactMap { $0 }
        return lines.joined(separator: "\n")
    }

    /// What is known about the opponent's deck. When they played what tells how fast it is.
    func rival(_ data: MatchSnapshot, _ details: CardDetails) -> [String] {
        var lines: [String] = []
        if let count = data.theirFirstCount, count > 0, count != 30 { lines.append("对手的套牌开局时有 \(count) 张牌（一般是 30 张）。") }
        for card in data.shownFirst ?? [] {
            let text = details.line(card)
            lines.append("开局时公开过，对手套牌里有「\(card.shownName)」（\(card.cost) 费）" + (text.isEmpty ? "。" : "：" + text))
        }
        let turns = Dictionary(grouping: data.plays, by: \.turn).sorted { $0.key < $1.key }.map { turn, plays in
            "第 \(turn) 回合 " + plays.map { $0.card.shownName + ($0.created == true ? "（非套牌自带）" : "") }.joined(separator: "，")
        }
        lines.append("对手本局已打出：" + (turns.isEmpty ? "无" : turns.joined(separator: "；")))
        return lines
    }

    /// Puts halves together that have come to lie side by side, as the game does.
    static func join(_ hand: inout [Held]) {
        while let i = hand.indices.dropLast().first(where: { hand[$0].half?.other == hand[$0+1].entityID }) {
            let (left, right) = (hand[i], hand[i+1])
            hand[i] = Held(entityID: left.entityID, card: left.half!.whole, kind: left.kind, cost: max(left.cost, right.cost), price: left.price, attack: left.attack,
                           health: left.health, spellDamage: left.spellDamage+right.spellDamage, isLocked: false, lock: nil, counter: 0, effects: left.effects+right.effects)
            hand.remove(at: i+1)
        }
    }

    /// Whether this half lies further to the left than the other one.
    private func isLeft(_ e: Held) -> Bool {
        guard let other = e.half?.other, let mine = hand.firstIndex(where: { $0.entityID == e.entityID }), let its = hand.firstIndex(where: { $0.entityID == other }) else { return true }
        return mine < its
    }

    /// The numbers of these cards go up during the match, and the log has the present ones.
    private static let growing: Set<String> = ["MEND_500", "MEND_502", "MEND_504"]
    private static func current(_ text: String, of e: Held) -> String {
        if growing.contains(e.card.id), e.counter > 0, let range = text.range(of: "[0-9]+", options: .regularExpression) {
            let times = e.second ?? 1, isMore = Int(text[range]) != e.counter
            return text.replacingCharacters(in: range, with: String(e.counter)) + (times > 1 ? "这个效果连续触发 \(times) 次。" : "")
                + (isMore || times > 1 ? "（前面打出的牌带来的提高已经算进这些数字）" : "")
        }
        if e.card.id == "FIR_911", e.counter > 0, let left = e.second, left > 0 {
            return "抽 \(e.counter) 张牌。" + (left > 1 ? "（每回合多抽 1 张，还能留 \(left) 个回合，之后会被弃掉）" : "（这是最后一个回合，不用就会被弃掉）")
        }
        return text
    }

    /// Of all these cards, after putting together whatever fits.
    private func price(of row: [Held]) -> Int {
        guard let first = row.first else { return 0 }
        if let other = first.half?.other, let end = row.firstIndex(where: { $0.entityID == other }) {
            return max(first.cost, row[end].cost) + price(of: Array(row[1..<end])) + price(of: Array(row[(end+1)...]))
        }
        return first.cost + price(of: Array(row.dropFirst()))
    }

    /// What it takes to put two halves together, and what comes out of it. Seen nine times in the logs of 2026-12-28.
    private func pairs(_ details: CardDetails) -> [String] {
        hand.indices.compactMap { i -> String? in
            guard let half = hand[i].half, let j = hand.firstIndex(where: { $0.entityID == half.other }), i < j else { return nil }
            let left = hand[i], right = hand[j], between = Array(hand[(i+1)..<j]), name = half.whole.shownName
            let cost = max(left.cost, right.cost), before = price(of: between), total = before + cost
            // The Coin pays for itself and a bit more.
            let mana = mana + between.filter { $0.card.name == "幸运币" }.count
            var text = details.line(half.whole)
            if text.hasPrefix("裂变") { text = String(text.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
            let bonus = left.spellDamage + right.spellDamage, locked = between.first(where: \.isLocked)
            let isPlain = between.allSatisfy { $0.price == 0 } && left.price == 0 && right.price == 0
            var row = "「\(name)」的两个半张中间隔着 \(between.count) 张牌：" + between.map(\.card.shownName).joined(separator: "、") + "。"
            if between.contains(where: { one in between.contains { $0.entityID == one.half?.other } }) { row += "里面还有一对半张，先把那一对拼回再打出。" }
            row += "把它们全部打出后，两个半张马上自动拼回一张，手牌再少 1 张。拼回后只付一次 \(cost) 费，两个效果都有：" + text
            if bonus > 0 { row += "两个半张的加成合在一起，每段伤害 +\(bonus)。" }
            if left.cost < half.whole.cost || right.cost < half.whole.cost { row += "费用可能还会更低，因为两边的减费会合在一起。" }
            if let locked { return row + "但「\(locked.card.shownName)」现在锁住了，打不出去。" }
            let cheaper = between.filter { $0.cost < $0.card.cost }.count + (cost < half.whole.cost ? 1 : 0)
            if isPlain {
                row += total <= mana ? "本回合来得及：先打中间的（共 \(before) 费），再打拼回的（\(cost) 费），一共 \(total) 费。"
                    : before <= mana ? "本回合法力 \(mana)，来得及拼回，但拼回的那张要留到以后打（中间的共 \(before) 费）。"
                    : "本回合法力 \(mana)，光打中间的就要 \(before) 费，拼不回去。"
                if cheaper > 1 { row += "这是按现在的费用算的，如果减费只对下一张牌有效，就要多付。" }
            }
            return row + "不拼的话，两个半张要各付各的费用。新抽到或发现的牌都放在最右边，不会隔在中间。"
        }
    }

    /// Cards beyond the limit are lost. Some take two places when we draw them, seen in the logs of 2026-12-28.
    private func room(for data: MatchSnapshot, _ details: CardDetails) -> [String] {
        let limit = handLimit ?? 10
        var lines = ["玩家手里有 \(hand.count) 张牌，上限 \(limit) 张，超过上限的牌会直接销毁（爆牌）。"
                     + (isAhead && hand.count >= limit ? "现在已经满了，玩家回合开始抽的那张会爆掉。" : "")]
        let left = data.remaining.filter { details.line($0.key).hasPrefix("裂变") }.reduce(0) { $0 + $1.value }
        let mine = hand.map(\.card) + (choice?.options.map(\.card) ?? [])
        if left > 0 || mine.contains(where: { details.line($0).contains("裂变") }) {
            lines.append("「裂变」的意思：抽到或获得这张牌时，它会裂成两个半张，一个放到手牌最左边，一个放到最右边，占 2 个位置，每半张都是全价；只剩 1 个位置时，另一半会爆掉。"
                         + "把中间的手牌都打掉，让两个半张挨在一起，就会自动拼回完整的一张，只占 1 个位置，也只付一次费用。"
                         + (left > 0 ? "牌库里还有 \(left) 张裂变牌，抽牌时要按可能抽到它来数。" : "")
                         + (mine.contains { details.line($0).contains("已拼合") } ? "写明「已拼合」的只占 1 个位置。" : ""))
        }
        return lines
    }

    /// The same numbers as in the sidebar.
    private func sums(_ lethal: Lethal) -> [String] {
        var lines: [String] = []
        // While we choose, it still counts what we had before.
        if !isAhead, choice == nil, let ours = lethal.ours {
            let end: String
            switch ours.note {
            case .short(let missing): end = "还差 \(missing) 点。看不懂的牌没有算，所以实际可能更多"
            case .enough: end = "能打死对手"
            case .secret: end = "数字够打死对手，但对手有奥秘"
            case .taunt, .unsure, .none: end = "数字够打死对手，但场上有牌可能会挡住"
            }
            lines.append("应用算过：玩家本回合用手牌、英雄技能和场上的攻击，至少能打对手 \(ours.damage) 点，对手 \(ours.health) 血，\(end)。")
        }
        if let theirs = lethal.theirs, !isAhead || theirs.damage > 0 {
            let end: String
            switch theirs.note {
            case .enough: end = "够打死玩家"
            case .taunt: end = "数字够打死玩家，但有玩家的嘲讽挡着"
            case .secret: end = "数字够打死玩家，但玩家有奥秘"
            case .unsure: end = "数字够打死玩家，但场上有牌可能会挡住"
            case .short, .none: end = "还打不死玩家"
            }
            lines.append("应用算过：对手\(isAhead ? "这回合还没用的" : "下回合光靠眼前的")随从和英雄攻击能打玩家 \(theirs.damage) 点，玩家 \(theirs.health) 血，\(end)。"
                         + "对手的手牌、回合结束时触发的效果没有算。")
        }
        return lines
    }
}
