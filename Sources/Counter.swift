import Foundation

/// The opponent's deck, as recognised from its code.
struct CounterFoe {
    let deck: Deck // each card as it is printed in Standard
    var heroClass: String { deck.heroClass }
}

/// Text with cards in it.
enum Prose: Equatable {
    case text(String), card(Card)
}

/// A deck against another one, and how to play it. Everything in it has been checked.
struct CounterPlan {
    struct Tip {
        let card: Card
        let text: [Prose]
    }
    struct Phase {
        let when: String
        let text: [Prose]
    }
    let deck: Deck
    let heroClass: String
    let why: [Prose], core: [Prose], weakness: [Prose]
    let keep: [Tip] // in the opening hand
    let turns: [Phase]
    let watch: [Tip] // cards of the opponent
    let dust: Int // to craft all of it
}

/// What is wrong with an answer, in words that the AI gets back.
struct CounterFault: Error, Equatable {
    let reasons: [String]
}

/// Asks an AI for a deck against another one, and checks what it answers. The AI only sees
/// card texts. It refers to a card by a short code, so that no name can be mistaken.
struct CardBook {
    private struct Entry {
        let card: Card
        let info: CardInfo
        let code: String
        let classes: [String]
    }
    let catalog: Catalog
    let details: CardDetails
    private var entries: [Entry] = []
    private var codes: [String: Entry] = [:]
    private var names: [String: Entry] = [:]
    private var powers: [String: String] = [:] // by class
    private var bundles: [String] = [] // IDs of cards that bring others into the deck

    private static let letters = ["DEATHKNIGHT": "K", "DEMONHUNTER": "E", "DRUID": "D", "HUNTER": "H", "MAGE": "F", "PALADIN": "Q",
                                  "PRIEST": "P", "ROGUE": "R", "SHAMAN": "S", "WARLOCK": "W", "WARRIOR": "Z", "NEUTRAL": "N"]
    private static let races = ["QUILBOAR": "野猪人", "DRAENEI": "德莱尼", "NAGA": "纳迦", "TOTEM": "图腾", "PIRATE": "海盗", "DEMON": "恶魔",
                                "UNDEAD": "亡灵", "MURLOC": "鱼人", "MECHANICAL": "机械", "DRAGON": "龙", "ELEMENTAL": "元素", "BEAST": "野兽", "ALL": "全部类型"]
    private static let schools = ["FROST": "冰霜", "FIRE": "火焰", "ARCANE": "奥术", "NATURE": "自然", "HOLY": "神圣", "SHADOW": "暗影", "FEL": "邪能"]
    private static let runes: [Character: String] = ["B": "鲜血", "F": "冰霜", "U": "邪恶"]
    private static let kinds = ["MINION": "随从", "SPELL": "法术", "WEAPON": "武器", "LOCATION": "地标", "HERO": "英雄"]

    init(catalog: Catalog, related: Related, details: CardDetails) {
        (self.catalog, self.details) = (catalog, details)
        let pool = related.pool.compactMap { card in details.lookup(card).map { (card, $0) } }
        var counts: [String: Int] = [:]
        for (card, info) in pool.sorted(by: { ($0.0.cost, $0.0.dbfId) < ($1.0.cost, $1.0.dbfId) }) {
            let classes = info.classes ?? [card.cardClass]
            guard let letter = classes.count > 1 ? "M" : Self.letters[classes[0]] else { continue }
            counts[letter, default: 0] += 1
            let entry = Entry(card: card, info: info, code: letter + String(counts[letter]!), classes: classes)
            entries.append(entry)
            codes[entry.code] = entry
            names[card.name] = entry
            if info.text.hasPrefix("奇闻") { bundles.append(card.id) }
        }
        for card in catalog.all where card.id.range(of: "^HERO_[0-9][0-9]bp$", options: .regularExpression) != nil {
            powers[card.cardClass] = details.lookup(card).map { Related.oneLine($0.text) }
        }
    }

    /// Some cards change how a deck is built: they bring others with them, need a sideboard or another deck size.
    private static func isPlain(_ info: CardInfo) -> Bool {
        !["奇闻", "构筑套牌时", "套牌容量", "你的套牌为"].contains(where: info.text.contains)
    }

    /// In any print, because the game accepts an older one as well.
    func isStandard(_ card: Card) -> Bool { names[card.name] != nil }

    // MARK: The opponent's deck

    /// Reads a bare code, or the text that the game copies with it.
    func recognise(_ text: String) throws -> CounterFoe {
        let words = text.matches(of: #/AAE[A-Za-z0-9+\/]*={0,2}/#).map { String($0.output) } // also within a link or quotes
        guard let code = words.first else { throw LocalError("没有找到套牌代码。它以 AAE 开头，请从游戏或网站重新复制。") }
        guard Set(words).count == 1 else { throw LocalError("这里有好几套牌的代码，请只留一套。") }
        guard let format = Catalog.format(of: code) else { throw LocalError("这段代码不完整，请重新复制整段。") }
        guard format == 2 else { throw LocalError(format == 1 ? "这是狂野模式的套牌，这里只能分析标准模式。" : "这不是标准模式的套牌，这里只能分析标准模式。") }
        let deck: Deck
        do { deck = try catalog.decode(code) } catch { throw LocalError("这段代码不完整，或者里面全是认不出的牌，请重新复制整段。") }
        guard deck.unlisted == 0 else { throw LocalError("有 \(deck.unlisted) 张牌认不出来，可能是新出的牌，请先在设置里更新卡牌数据。") }
        var cards: [Card: Int] = [:], strange: [Card] = []
        for (card, n) in deck.cards {
            // Somebody can own an older print of a card that is in Standard.
            if let entry = names[card.name] { cards[entry.card, default: 0] += n }
            else if bundles.contains(where: { card.id.hasPrefix($0 + "t") }) { cards[card] = n }
            else { strange.append(card) }
        }
        if let first = strange.min(by: { $0.dbfId < $1.dbfId }) {
            throw LocalError("「\(first.name)」" + (strange.count > 1 ? "等 \(strange.count) 种牌" : "") + "不在标准模式里，这里只能分析标准模式。")
        }
        return CounterFoe(deck: Deck(name: "对手的套牌", code: code, cards: cards))
    }

    // MARK: The question

    /// Everything that only this class can put into a Standard deck, one line for each card.
    func pool(of heroClass: String) -> [String] {
        entries.filter { $0.classes.contains(heroClass) }.map { line($0.card, $0.info, nil, $0.classes) }
    }
    /// Whether a deck of this class can have such a card.
    func allows(_ name: String, in heroClass: String) -> Bool {
        names[name].map { $0.classes.contains(heroClass) || $0.classes.contains("NEUTRAL") } ?? false
    }

    private func line(_ card: Card, _ info: CardInfo, _ code: String?, _ classes: [String]) -> String {
        var text = (code.map { $0 + " " } ?? "") + "\(card.name) \(card.cost)费\(Self.kinds[card.type] ?? "")"
        switch card.type {
        case "MINION": text += "\(info.attack ?? 0)/\(info.health ?? 0)"
        case "WEAPON": text += "\(info.attack ?? 0)/\(info.durability ?? info.health ?? 0)"
        case "LOCATION": text += "耐久\(info.health ?? 0)"
        default: break
        }
        var traits = (info.races ?? []).compactMap { Self.races[$0] } + [info.school.flatMap { Self.schools[$0] }].compactMap { $0 }
        if info.rarity == "LEGENDARY" { traits.append("传说") }
        if let runes = info.runes { traits.append("符文" + runes.compactMap { Self.runes[$0] }.joined()) }
        if classes.count > 1 { traits.append(classes.compactMap(HeroClass.name).joined(separator: "、")) }
        if !traits.isEmpty { text += "（" + traits.joined(separator: "，") + "）" }
        return text + "：" + Related.oneLine(info.text).filter { !$0.isWhitespace }
    }

    func question(against foe: CounterFoe) -> Question {
        let theirs = foe.deck.cards.sorted(by: { ($0.key.cost, $0.key.dbfId) < ($1.key.cost, $1.key.dbfId) }).map { card, n -> String in
            guard let entry = names[card.name], entry.card == card else { return "\(n)张 \(card.name) \(card.cost)费" }
            return "\(n)张 " + line(card, entry.info, entry.code, entry.classes)
        }
        let groups = HeroClass.all.map { ($0.name, Self.letters[$0.id]!) } + [("双职业", "M"), ("中立", "N")]
        let choice = groups.map { name, letter in
            "【\(name)】\n" + entries.filter { $0.code.hasPrefix(letter) && Self.isPlain($0.info) }
                .map { line($0.card, $0.info, $0.code, $0.classes) }.joined(separator: "\n")
        }
        let powers = HeroClass.all.map { "\($0.name)：\(self.powers[$0.id] ?? "")" }
        let text = Self.request.replacingOccurrences(of: "<职业>", with: HeroClass.name(foe.heroClass) ?? "未知职业")
            .replacingOccurrences(of: "<对手>", with: theirs.joined(separator: "\n"))
            .replacingOccurrences(of: "<技能>", with: powers.joined(separator: "\n"))
            .replacingOccurrences(of: "<候选>", with: choice.joined(separator: "\n\n"))
        return Question(role: Self.role, text: text, shape: Self.shape, limit: 240)
    }
    /// The same question, with what was wrong. Nothing is kept between two questions.
    func question(against foe: CounterFoe, after answer: Data, _ fault: CounterFault) -> Question {
        var question = question(against: foe)
        question.text += "\n\n你上一次的回答：\n" + String(decoding: answer.prefix(20_000), as: UTF8.self) +
            "\n\n它不能用，原因：\n" + fault.reasons.map { "- " + $0 }.joined(separator: "\n") + "\n\n请改正，重新给出完整的回答。"
        return question
    }

    private static let role = "你是炉石传说标准模式的组牌顾问。只根据玩家给出的卡牌文字回答，不使用任何工具，直接给出最终结果。"
    /// Tried on two decks. Try it again after changing it.
    private static let request = """
    你在帮一位炉石传说标准模式玩家配一套克制指定对手的套牌。不要运行命令，不要读文件，不要上网，不要提问，直接回答。

    只依据下面写出的卡牌文字，不要凭记忆补充卡牌效果，记忆里的旧版本可能已经改过。看不懂的关键词不要猜，少用带它的牌。没有对阵胜率数据，不要写胜率或百分比。

    先想清楚对手怎么赢、大约第几回合赢、有几张清场、能回多少血、有哪些嘲讽，再挑一个打法正好打在它弱点上的职业，不要只挑强牌。

    组牌规则，必须全部满足：
    - 正好 30 张，只能用一个职业的牌和中立牌（编号 N 开头）。双职业牌（编号 M 开头）写明了哪些职业能用。
    - 每张牌最多 2 张，标了「传说」的最多 1 张。
    - 死亡骑士有 3 个符文位：鲜血、冰霜、邪恶分别取所用牌里要求最多的个数，三个数加起来不能超过 3。
    - 费用要连得上，前 3 回合有事可做。有条件的牌（需要某个类型、某种法术、已受伤的随从等），这套牌要能稳定满足它的条件，否则不要用。

    回答：
    - hero：职业。
    - why：为什么选这个职业、为什么克制对手，80 到 160 字，要说到对手的哪些牌不好用了。
    - core：核心打法，一两句话。
    - keep：起手留哪些牌，3 到 5 种，都要在新卡组里，reason 说明为什么留。
    - turns：按回合说怎么打，分成「1～4 费」「5～6 费」「7 费以后」三段，每段 60 到 140 字，写清先出什么、为什么、什么时候直接打英雄。
    - watch：要防的对手的牌，3 到 6 种，都要在对手的套牌里，advice 说清它会造成什么、怎么应对。
    - weakness：这套牌的弱点，什么情况会输，40 到 100 字。
    - cards：30 张牌，card 写编号，count 写张数。写完数一遍，张数合计必须是 30。

    文字里提到牌时，写方括号加编号，例如 [N12]，应用会自动换成牌名，不要自己写牌名。玩家不熟悉卡牌，每段里第一次提到一张牌时，用几个字说它做什么，例如「[N12]，2 费打 3 点」，说的必须和卡牌文字一致。只提新卡组和对手套牌里的牌。用大白话，不用黑话，不用「节奏」「铺场」「解场」这类词。

    对手是<职业>，套牌：
    <对手>

    各职业的英雄技能，都是 2 费：
    <技能>

    可以用的牌，格式是「编号 牌名 费用类型攻击/生命（类型等）：效果」：
    <候选>
    """
    private static let shape: String = {
        func object(_ fields: [(String, String)]) -> String {
            "{\"type\":\"object\",\"additionalProperties\":false,\"required\":[" + fields.map { "\"\($0.0)\"" }.joined(separator: ",") +
                "],\"properties\":{" + fields.map { "\"\($0.0)\":\($0.1)" }.joined(separator: ",") + "}}"
        }
        func list(_ item: String) -> String { "{\"type\":\"array\",\"items\":\(item)}" }
        let text = "{\"type\":\"string\"}"
        let heroes = "{\"type\":\"string\",\"enum\":[" + HeroClass.all.map { "\"\($0.name)\"" }.joined(separator: ",") + "]}"
        return object([("hero", heroes), ("why", text), ("core", text),
                       ("keep", list(object([("card", text), ("reason", text)]))),
                       ("turns", list(object([("when", text), ("plan", text)]))),
                       ("watch", list(object([("card", text), ("advice", text)]))), ("weakness", text),
                       ("cards", list(object([("card", text), ("count", "{\"type\":\"integer\"}")])))])
    }()

    // MARK: The answer

    private struct Answer: Decodable {
        struct Keep: Decodable { let card: String, reason: String }
        struct Turn: Decodable { let when: String, plan: String }
        struct Watch: Decodable { let card: String, advice: String }
        struct Pick: Decodable { let card: String, count: Int }
        let hero: String, why: String, core: String, weakness: String
        let keep: [Keep], turns: [Turn], watch: [Watch], cards: [Pick]
    }

    private func entry(_ code: String) -> Entry? { codes[code.trimmingCharacters(in: CharacterSet(charactersIn: " []【】「」"))] }

    /// Nothing gets through that isn't a legal deck. Advice about cards in neither deck is left out.
    func read(_ data: Data, against foe: CounterFoe) throws -> CounterPlan {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw CounterFault(reasons: ["回答的格式不对。"]) }
        guard let heroClass = HeroClass.all.first(where: { $0.name == answer.hero })?.id else { throw CounterFault(reasons: ["没有「\(answer.hero)」这个职业。"]) }
        var reasons: [String] = [], picks: [Card: Int] = [:]
        for pick in answer.cards {
            guard let entry = entry(pick.card) else { reasons.append("没有编号为 \(pick.card) 的牌。"); continue }
            picks[entry.card, default: 0] += min(99, max(-99, pick.count))
        }
        reasons += faults(in: picks, heroClass: heroClass)
        guard reasons.isEmpty else { throw CounterFault(reasons: reasons) }
        guard let code = catalog.encode(picks, heroClass: heroClass), let deck = try? catalog.decode(code, name: "克制" + (HeroClass.name(foe.heroClass) ?? "对手")),
              deck.cards == picks else { throw CounterFault(reasons: ["这套牌生成不了套牌代码。"]) }

        let ours = Set(picks.keys.map(\.name)), theirs = Set(foe.deck.cards.keys.map(\.name)), both = ours.union(theirs)
        func tip(_ code: String, _ text: String, in owned: Set<String>) -> CounterPlan.Tip? {
            guard let card = entry(code)?.card, owned.contains(card.name) else { return nil }
            let text = prose(text, about: both)
            return text.isEmpty ? nil : .init(card: card, text: text)
        }
        let plan = CounterPlan(deck: deck, heroClass: heroClass, why: prose(answer.why, about: both), core: prose(answer.core, about: both),
                               weakness: prose(answer.weakness, about: both), keep: answer.keep.compactMap { tip($0.card, $0.reason, in: ours) },
                               turns: answer.turns.map { .init(when: $0.when, text: prose($0.plan, about: both)) }.filter { !$0.text.isEmpty },
                               watch: answer.watch.compactMap { tip($0.card, $0.advice, in: theirs) },
                               dust: picks.reduce(0) { $0 + dust($1.key) * $1.value })
        for (part, isEmpty) in [("why", plan.why.isEmpty), ("core", plan.core.isEmpty), ("keep", plan.keep.isEmpty), ("turns", plan.turns.isEmpty),
                                ("watch", plan.watch.isEmpty), ("weakness", plan.weakness.isEmpty)] where isEmpty {
            reasons.append("\(part) 是空的，或者说的都是两套牌以外的牌。")
        }
        guard reasons.isEmpty else { throw CounterFault(reasons: reasons) }
        return plan
    }

    /// Why this isn't a legal Standard deck for the class.
    func faults(in cards: [Card: Int], heroClass: String) -> [String] {
        var reasons: [String] = [], runes: [Character: Int] = [:]
        for (card, n) in cards.sorted(by: { $0.key.dbfId < $1.key.dbfId }) {
            guard let entry = names[card.name], entry.card == card else { reasons.append("「\(card.name)」不在标准模式里。"); continue }
            let title = "[\(entry.code)]「\(card.name)」"
            if !Self.isPlain(entry.info) { reasons.append(title + "不在可以用的牌里。") }
            if entry.classes != ["NEUTRAL"] && !entry.classes.contains(heroClass) { reasons.append(title + "不是\(HeroClass.name(heroClass) ?? "")能用的牌。") }
            let most = entry.info.rarity == "LEGENDARY" ? 1 : 2
            if !(1...most).contains(n) { reasons.append(title + "放了 \(n) 张，最多 \(most) 张。") }
            for rune in Set(entry.info.runes ?? "") { runes[rune] = max(runes[rune] ?? 0, entry.info.runes!.filter { $0 == rune }.count) }
        }
        let total = cards.values.reduce(0, +)
        if total != 30 { reasons.append("一共 \(total) 张，应该正好 30 张。") }
        if runes.values.reduce(0, +) > 3 {
            reasons.append("符文位不够：" + "BFU".compactMap { rune in runes[rune].map { Self.runes[rune]! + " \($0) 个" } }.joined(separator: "、") + "，加起来不能超过 3 个。")
        }
        return reasons
    }

    /// What it costs to craft. Everybody owns the Core set.
    private func dust(_ card: Card) -> Int {
        guard let info = names[card.name]?.info, info.set != "CORE" else { return 0 }
        return ["COMMON": 40, "RARE": 100, "EPIC": 400, "LEGENDARY": 1600][info.rarity ?? ""] ?? 0
    }

    /// Puts cards in place of their codes. A sentence with a card that is in neither deck would
    /// mislead, and a win rate would be made up, so those sentences go.
    func prose(_ text: String, about owned: Set<String>) -> [Prose] {
        var result: [Prose] = []
        func add(_ text: Substring) {
            guard !text.isEmpty else { return }
            if case .text(let before)? = result.last { result[result.count-1] = .text(before + text) } else { result.append(.text(String(text))) }
        }
        // 「[H12]」, [H12], a bare H12, or a name in quotes.
        let mention = #/「\[([A-Za-z0-9]+)\]」|[\[【]([A-Za-z0-9]+)[\]】]|([A-Za-z0-9]+)|[「《]([^「」《》\[\]【】]{1,20})[」》]/#
        let text = text.replacing(#/\[\s*(\[[A-Za-z0-9]+\])\s*\]/#) { String($0.1) } // some models write two pairs
        sentences: for sentence in Self.sentences(text) {
            if sentence.contains("胜率") || sentence.contains(where: { "%％".contains($0) }) { continue }
            var parts: [Prose] = [], at = sentence.startIndex
            for found in sentence.matches(of: mention) {
                let code = (found.1 ?? found.2)?.uppercased()
                guard let entry = code.map({ codes[$0] }) ?? found.3.map({ codes[String($0)] }) ?? found.4.map({ names[String($0)] }) ?? nil else {
                    if code != nil { continue sentences } // it stands for nothing
                    continue
                }
                guard owned.contains(entry.card.name) else { continue sentences }
                parts += [.text(String(sentence[at..<found.range.lowerBound])), .card(entry.card)]
                at = found.range.upperBound
            }
            parts.append(.text(String(sentence[at...])))
            for part in parts { if case .text(let text) = part { add(text[...]) } else { result.append(part) } }
        }
        return result
    }
    private static func sentences(_ text: String) -> [Substring] {
        var found: [Substring] = [], start = text.startIndex
        for i in text.indices where "。！？\n".contains(text[i]) {
            found.append(text[start...i])
            start = text.index(after: i)
        }
        return found + (start < text.endIndex ? [text[start...]] : [])
    }
}
