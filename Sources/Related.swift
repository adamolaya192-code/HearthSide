import Foundation

/// One thing that a card's effect can lead to, e.g. everything its Battlecry can Discover.
struct RelatedGroup: Equatable {
    struct Section: Equatable {
        let title: String
        let cards: [Card]
    }
    /// How the game picks from these cards.
    enum Way: Equatable {
        case known // particular cards, or what is left in our deck
        case three // three different cards to choose from
        case types // one card for each minion type, three of which are offered
        case random // each as likely as the others
    }
    let title: String // 可发现
    let phrase: String // 战吼随从牌, in the card's own words
    let scope: String // 萨满祭司与中立
    let sections: [Section]
    var note: String? = nil
    var copies: [Card: Int]? = nil // what is left, for effects that use our own deck
    var way = Way.known
    var summoned = false // straight onto the board, so without its Battlecry
    /// A minion with two types can appear in two sections.
    var cards: [Card] {
        var seen = Set<Card>()
        return sections.flatMap(\.cards).filter { seen.insert($0).inserted }
    }
}

/// The game offers different cards depending on who uses the effect.
struct RelatedContext: Equatable {
    var heroClass = ""
    var deck: [Card: Int]? = nil // nil for the opponent, whose deck isn't known
    var played: Set<String> = [] // minion types used this match
}

extension RelatedContext {
    init(_ data: MatchSnapshot, deck: Deck?, mine: Bool, details: CardDetails) {
        heroClass = mine ? data.ownClass ?? deck?.heroClass ?? "" : data.opponentClass
        if mine { self.deck = data.remaining }
        for play in mine ? data.ownPlays ?? [] : data.plays { played.formUnion(details.lookup(play.card)?.races ?? []) }
    }
}

/// Reads the Chinese card text and lists the cards it can produce. The table has
/// no such links. Anything that isn't fully understood gives no list at all.
struct Related: Sendable {
    /// Main thread only. AppState replaces it together with the card table.
    static var shared = Related() { didSet { Purpose.forget() } }

    fileprivate struct Entry: Sendable {
        let card: Card
        let info: CardInfo
        let classes: Set<String>
        let words: Set<String>

        init(_ card: Card, _ info: CardInfo) {
            self.card = card
            self.info = info
            classes = Set(info.classes ?? [card.cardClass])
            words = Set(Wording.keywords.filter { info.tags?.contains($0.tag) == true }.map(\.word))
                .union(Wording.leading(info.text))
        }
    }

    private static let playable: Set<String> = ["MINION", "SPELL", "WEAPON", "LOCATION", "HERO"]
    private var details = CardDetails(url: nil)
    private var standard: [Entry] = []
    private var past: [Entry] = []
    private var tokens: [Card] = []
    private var names: [String: [Card]] = [:]
    private var ids: [String: Card] = [:]
    private var current = Set<String>() // IDs in Standard

    init() {}

    init(catalog: Catalog, details: CardDetails) {
        self.details = details
        let chinese = Locale(identifier: "zh_CN")
        let cards = catalog.all.sorted {
            if $0.cost != $1.cost { return $0.cost < $1.cost }
            let order = $0.name.compare($1.name, locale: chinese)
            return order == .orderedSame ? $0.dbfId < $1.dbfId : order == .orderedAscending
        }
        var owned: [Entry] = []
        for card in cards {
            guard let info = details.lookup(card) else { continue }
            if info.set != nil, Self.playable.contains(card.type) { owned.append(Entry(card, info)) }
            guard Self.playable.contains(card.type) || card.type == "HERO_POWER",
                  !Self.otherModes.contains(where: card.id.hasPrefix) else { continue }
            ids[card.id] = card
            names[card.name, default: []].append(card)
            if info.set == nil { tokens.append(card) }
        }
        let sets = Self.standardSets(owned)
        standard = owned.filter { sets.contains($0.info.set!) }
        current = Set(standard.map(\.card.id))
        var seen = Set(standard.map(\.card.name))
        past = owned.sorted { $0.card.dbfId < $1.card.dbfId }.filter { seen.insert($0.card.name).inserted }
        let place = Dictionary(uniqueKeysWithValues: cards.enumerated().map { ($1.dbfId, $0) })
        past.sort { place[$0.card.dbfId]! < place[$1.card.dbfId]! }
        for name in names.keys {
            names[name]!.sort { ($0.id.count, $0.dbfId) < ($1.id.count, $1.dbfId) }
        }
    }

    /// Battlegrounds, Mercenaries, adventures and Tavern Brawls reuse card names.
    private static let otherModes = ["BG", "TB", "LETL", "LT", "BOM_", "Story_", "PVPDR", "FB_", "RLK_Prologue", "Prologue", "VAN_", "TU"]

    /// Core, event cards, and the expansions of this and the previous year. A year
    /// has three, counted here from the first one of 2025, so a downloaded table
    /// can rotate them without a new version of the app.
    private static func standardSets(_ cards: [Entry]) -> Set<String> {
        var ids: [String: [Int]] = [:]
        for entry in cards { ids[entry.info.set!, default: []].append(entry.card.dbfId) }
        // Late additions spread a set's numbers, but not its middle.
        let middle = ids.mapValues { $0.sorted()[$0.count / 2] }
        guard let start = middle["EMERALD_DREAM"] else { return [] }
        let expansions = middle.filter {
            $0.value >= start && ids[$0.key]!.count >= 120 && !$0.key.hasPrefix("CORE")
        }.sorted { $0.value < $1.value }.map(\.key)
        let year = (expansions.count - 1) / 3
        return Set(expansions.dropFirst(max(0, year - 1) * 3)).union(["CORE", "EVENT"])
    }

    var isEmpty: Bool { standard.isEmpty }
    /// Every card that Standard decks can use, for checks.
    var pool: [Card] { standard.map(\.card) }

    /// The Standard secrets of a class, for guessing what the opponent has up.
    func secrets(of heroClass: String) -> [(card: Card, text: String)] {
        standard.filter { $0.info.tags?.contains("SECRET") == true && $0.classes.contains(heroClass) }
            .map { ($0.card, $0.info.text) }
    }

    // MARK: From text to cards

    func groups(for card: Card, in context: RelatedContext) -> [RelatedGroup] {
        guard let info = details.lookup(card) else { return [] }
        let text = String(info.text.filter { !$0.isWhitespace })
        var found: [RelatedGroup] = []
        var made: [Card] = []
        var at = text.startIndex
        while at < text.endIndex {
            guard let (verb, effect) = Wording.verbs.first(where: { text[at...].hasPrefix($0.word) }) else {
                at = text.index(after: at)
                continue
            }
            let before = text[..<at]
            var reading = Wording(rest: text[text.index(at, offsetBy: verb.count)...])
            let start = reading.rest
            if let group = group(effect, verb: verb, before: before, reading: &reading, card: card, info: info, context: context) {
                if !found.contains(group) { found.append(group) }
            } else {
                reading.rest = start
                made += named(&reading, by: card)
            }
            at = reading.rest.startIndex
        }
        let tokens = linked(to: card, text: text, context: context)
        // 获取一张祝福 means the 太阳的祝福 from its own set, not an older card called 祝福.
        made.removeAll { other in
            !other.id.hasPrefix(Self.set(of: card)) && !Wording.families.contains { $0.ids.contains(other.id) } &&
                tokens.contains { $0.name != other.name && $0.name.hasSuffix(other.name) }
        }
        made += tokens
        // Animal Companions are gone once something replaces them for the rest of the game.
        if text.contains("动物伙伴替换") { made.removeAll { $0.id.hasPrefix("NEW1_03") } }
        if made.isEmpty { made = described(in: text, by: card) }
        var seen: Set = [look(card)]
        made = made.filter { seen.insert(look($0)).inserted }
        // Every combination of effects exists as a token of its own.
        if made.filter({ $0.name == card.name }).count > 8 { made.removeAll { $0.name == card.name } }
        if !made.isEmpty {
            found.append(RelatedGroup(title: "相关卡牌", phrase: "", scope: "", sections: [.init(title: "", cards: made)]))
        }
        if text.contains("具有黑暗之赐的") || text.contains("并具有黑暗之赐") {
            let gifts = Wording.gifts.compactMap { ids[$0] }
            if !gifts.isEmpty {
                found.append(RelatedGroup(title: "附带一种黑暗之赐", phrase: "", scope: "", sections: [.init(title: "", cards: gifts)]))
            }
        }
        return found
    }

    /// Card text breaks its lines to fit the card. Only a line that is just a
    /// keyword needs something in place of the break.
    static func oneLine(_ text: String) -> String {
        if text == "XX" { return "" } // filled in by the game
        return text.split(separator: "\n").reduce("") { result, line in
            let last = result.split { "，。；：".contains($0) }.last.map(String.init) ?? ""
            let ended = result.last.map { "，。；：".contains($0) } ?? true
            return result + (!ended && Wording.keywords.contains { $0.word == last } ? "，" : "") + line.trimmingCharacters(in: .whitespaces)
        }
    }

    private static func set(of card: Card) -> String { card.id.prefix { $0 != "_" } + "_" }

    /// Everything a player can tell apart. Many tokens exist several times.
    private func look(_ card: Card) -> [String] {
        let info = details.lookup(card)
        // A rewound card only loses the word itself.
        let text = (info?.text ?? "").replacingOccurrences(of: "回溯", with: "").filter { !$0.isWhitespace && !"，。".contains($0) }
        return [card.name, String(card.cost), card.type, info?.attack.map(String.init) ?? "", info?.health.map(String.init) ?? "", text]
    }

    private func group(_ effect: Wording.Effect, verb: String, before: Substring, reading: inout Wording,
                       card: Card, info: CardInfo, context: RelatedContext) -> RelatedGroup? {
        let start = reading.rest
        let ours = ["从你的牌库中", "从你的手牌和牌库中"].contains(where: before.hasSuffix)
        // 从中发现, 从敌方牌库中发现, 从你的手牌中召唤: not a pool that we know.
        guard ours || !(before.hasSuffix("中") || before.hasSuffix("牌库各")) else { return nil }
        guard var query = reading.query(attack: info.attack) else { return nil }
        let phrase = Wording.describe(start[..<reading.rest.startIndex])
        let random = query.random || verb.contains("随机")

        if ours || effect == .draw {
            guard query.isNarrow, let deck = context.deck, !query.past,
                  let title = [.discover: "可从牌库发现", .draw: "可从牌库抽到", .summon: "可从牌库召唤", .cast: "可从牌库施放"][effect] as String?
            else { return nil }
            if query.owner == nil { query.owner = .all }
            var left = deck.keys.compactMap { card in details.lookup(card).map { Entry(card, $0) } }
                .filter { query.accepts($0, context: context) }.map(\.card)
                .sorted { ($0.cost, $0.name) < ($1.cost, $1.name) }
            if let n = query.highest {
                var total = 0
                left = left.reversed().filter { card in
                    defer { total += deck[card] ?? 0 }
                    return total < n || card.cost == left.last?.cost
                }.reversed()
            }
            return RelatedGroup(title: title, phrase: phrase, scope: "剩余牌库", sections: Self.byCost(left),
                                note: left.isEmpty ? "牌库里已经没有这类牌" : nil, copies: deck.filter { left.contains($0.key) })
        }
        guard query.highest == nil else { return nil }

        let title: String
        switch effect {
        case .discover:
            guard query.isNarrow else { return nil }
            title = "可发现"
            if query.owner == nil { query.owner = .hero }
        case .get, .put, .summon:
            // 获取一张神圣法术牌，该牌可以…: one particular card, not a pool.
            guard random || (query.cost != nil || query.owner == .others || query.owner == .anyClass) && !reading.rest.hasPrefix("，该") else { return nil }
            if effect == .put {
                guard let place = ["置入你的手牌": "随机获取", "洗入你的牌库": "随机洗入牌库", "置于你对手的牌库顶": "随机放到对手牌库顶"]
                    .first(where: { reading.rest.hasPrefix($0.key) })?.value else { return nil }
                title = place
            } else { title = effect == .get ? "随机获取" : "随机召唤" }
        case .fill:
            guard let place = ["填满你的手牌": "随机获取", "填满你的面板": "随机召唤", "填满你对手的面板": "随机为对手召唤"]
                .first(where: { reading.rest.hasPrefix($0.key) })?.value else { return nil }
            title = place
        case .transform:
            guard random || before.split(whereSeparator: { "。；！：“".contains($0) }).last?.contains("随机") == true else { return nil }
            title = "随机变成"
        case .replace, .look:
            guard random else { return nil }
            title = effect == .replace ? "随机变成" : "随机出现"
        case .cast:
            guard random || before.hasSuffix("随机对敌人") else { return nil }
            title = "随机施放"
        case .equip:
            guard random else { return nil }
            title = "随机装备"
        case .draw: return nil
        }
        let source = query.past ? past : standard
        let owner = query.owner ?? .all
        query.owner = owner
        if [.hero, .own, .others].contains(owner), HeroClass.name(context.heroClass) == nil { return nil }
        let pool = source.filter { entry in
            // Quests and cards with three runes are never generated, and a card can't Discover itself.
            entry.info.tags?.contains("QUEST") != true && (entry.info.runes?.count ?? 0) < 3 &&
                !(effect == .discover && entry.card.name == card.name) && query.accepts(entry, context: context)
        }
        guard !pool.isEmpty else { return nil }
        var note = query.note
        let sections: [RelatedGroup.Section]
        if query.untried {
            // The game prepares one minion for each type and shows three of those,
            // so the few cards of a rare type come up far more often.
            sections = Wording.races.filter { !context.played.contains($0.tag) }.compactMap { race in
                let cards = pool.filter { $0.info.races?.contains(race.tag) == true }.map(\.card)
                return cards.isEmpty ? nil : .init(title: race.word, cards: cards)
            }.sorted { $0.cards.count < $1.cards.count }
            note = "每个类型各备一张，再给出三张。牌少的类型更容易遇到。"
        } else {
            sections = Self.byCost(pool.map(\.card), first: context.heroClass, details: details)
        }
        let scope = owner.label(context.heroClass) + (query.past ? " · 已退出标准模式" : "")
        let onBoard = effect == .summon || effect == .fill && title.contains("召唤") ||
            effect == .transform && !before.contains("手牌") || verb.contains("召唤")
        return RelatedGroup(title: title, phrase: phrase, scope: scope, sections: sections, note: note,
                            way: query.untried ? .types : effect == .discover ? .three : .random, summoned: onBoard)
    }

    /// The player's own class leads each cost, neutral cards follow.
    private static func byCost(_ cards: [Card], first own: String = "", details: CardDetails? = nil) -> [RelatedGroup.Section] {
        Dictionary(grouping: cards, by: { min($0.cost, 10) }).sorted { $0.key < $1.key }.map { cost, cards in
            let mine = cards.filter { ($0.cardClass == own || details?.lookup($0)?.classes?.contains(own) == true) && !own.isEmpty }
            let rest = cards.filter { !mine.contains($0) }
            return .init(title: cost == 10 ? "10 费以上" : "\(cost) 费", cards: mine + rest)
        }
    }

    // MARK: Particular cards

    /// 召唤两个3/6的水元素, 获取一张月火术和一张星火术: cards called by their names.
    private func named(_ reading: inout Wording, by card: Card) -> [Card] {
        var found: [Card] = []
        while true {
            let start = reading.rest
            let (cost, stats) = reading.lead()
            if let family = Wording.families.first(where: { reading.rest.hasPrefix($0.word) }) {
                reading.rest.removeFirst(family.word.count)
                guard reading.isAtEnd else { reading.rest = start; return found }
                found += family.ids.compactMap { ids[$0] }
            } else if let name = reading.name(where: { names[$0] != nil }) {
                let options = names[name]!.filter { option in
                    let info = details.lookup(option)
                    return (cost == nil || cost == option.cost) &&
                        (stats == nil || info?.attack == stats!.0 && (info?.health ?? info?.durability) == stats!.1)
                }
                // Prints from the same set come first, then the one in Standard.
                let set = Self.set(of: card)
                func rank(_ option: Card) -> Int {
                    option.id.hasPrefix(set) ? 0 : current.contains(option.id) ? 1 : 2
                }
                guard let pick = options.min(by: { rank($0) < rank($1) }) else {
                    reading.rest = start
                    return found
                }
                found.append(pick)
            } else {
                reading.rest = start
                return found
            }
            guard reading.take(from: ["以及", "和", "，"]) != nil else { return found }
        }
    }

    /// 召唤一条0/2的水蛭 is the 饱胀水蛭 that another card of the same set owns.
    private func described(in text: String, by card: Card) -> [Card] {
        var set = Self.set(of: card)
        if set == "CORE_" { set = String(card.id.dropFirst(5).prefix { $0 != "_" }) + "_" }
        var found: [Card] = []
        for match in text.matches(of: #/(\d+)/(\d+)(?:并[^的]{1,12})?的([^，。；！：（）“”]{1,8})/#) {
            guard let attack = Int(match.1), let health = Int(match.2) else { continue }
            let noun = String(match.3)
            if let token = tokens.first(where: {
                guard $0.id.hasPrefix(set), $0.type == "MINION", $0.name.hasSuffix(noun), let info = details.lookup($0) else { return false }
                return info.attack == attack && info.health == health
            }) { found.append(token) }
        }
        return found
    }

    /// Tokens carry the ID of the card that makes them, followed by a short suffix.
    private func linked(to card: Card, text: String, context: RelatedContext) -> [Card] {
        var base = card.id
        for prefix in ["CORE_", "Core_"] where base.hasPrefix(prefix) { base.removeFirst(prefix.count) }
        if let year = base.range(of: "_20[0-9][0-9]$", options: .regularExpression) { base.removeSubrange(year) }
        if card.type == "HERO", base.hasSuffix("h") { base.removeLast() }
        var found: [Card] = []
        // The Core copy and the first print usually have identical tokens.
        for prefix in [card.id, "CORE_" + base, base] where found.isEmpty {
            // A longer suffix is a token of a token, which matters only on its own.
            for pattern in ["^(t|hp|p|w)[0-9]*$", "^(t|hp|p|w)[0-9][0-9a-z]*$"] where found.isEmpty {
                found = tokens.filter {
                    guard $0.id.count > prefix.count, $0.id.hasPrefix(prefix), $0.id != "EDR_102t" else { return false }
                    let suffix = $0.id.dropFirst(prefix.count)
                    // Other cards ending in a letter are the two options of 抉择.
                    if suffix.count == 1, "abcd".contains(suffix.first!) { return $0.type == "MINION" || $0.type == "WEAPON" }
                    return suffix.range(of: pattern, options: .regularExpression) != nil
                }.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
            }
        }
        var extra: [String] = []
        if text.contains("兆示") { extra += [Wording.soldiers[context.heroClass]].compactMap { $0 } }
        if text.contains("灌注") { extra += [Wording.blessings[context.heroClass]].compactMap { $0 } }
        if text.contains("克苏恩"), text.contains("技能") { extra += ["BE_013t1", "BE_013t2", "BE_013t3", "BE_013t4"] }
        // Each grub carries the hero power of another class.
        if text.contains("幼虫"), card.id.hasPrefix("BE_") {
            found = (1...11).compactMap { ids["BE_720t\($0)"] }.filter { $0.cardClass != context.heroClass }
        }
        return extra.compactMap { ids[$0] } + found
    }
}

// MARK: - Card wording

private extension Related {
    enum Owner: Equatable {
        case all, hero, own, others, anyClass, named(Set<String>)
        func accepts(_ classes: Set<String>, hero: String) -> Bool {
            switch self {
            case .all: return true
            case .hero: return classes.contains(hero) || classes.contains("NEUTRAL")
            case .own: return classes.contains(hero)
            case .others: return !classes.contains(hero) && !classes.contains("NEUTRAL")
            case .anyClass: return !classes.contains("NEUTRAL")
            case .named(let wanted): return !wanted.isDisjoint(with: classes)
            }
        }
        func label(_ hero: String) -> String {
            let name = HeroClass.name(hero) ?? "本职业"
            switch self {
            case .all: return "所有职业与中立"
            case .hero: return name + "与中立"
            case .own: return name
            case .others: return "其他职业"
            case .anyClass: return "所有职业，不含中立"
            case .named(let ids): return HeroClass.all.filter { ids.contains($0.id) }.map(\.name).joined(separator: "、") + (ids.contains("NEUTRAL") ? "中立" : "")
            }
        }
    }

    enum Cost { case exactly([Int]), atLeast(Int), atMost(Int) }

    struct Query {
        var owner: Owner?
        var cost: Cost?
        var types = Set<String>()
        var races = Set<String>()
        var schools = Set<String>()
        var runes = Set<Character>()
        var words = Set<String>()
        var attacks: ((Int) -> Bool)?
        var ending: String? // 光环, 面具
        var legendary = false, past = false, random = false
        var typed = false, mixed = false, untried = false, secret = false
        var highest: Int?
        var note: String?

        /// "一张牌" alone says nothing worth listing.
        var isNarrow: Bool {
            cost != nil || owner != nil && owner != .all || !types.isEmpty || !races.isEmpty || !schools.isEmpty || !runes.isEmpty || !words.isEmpty ||
                attacks != nil || ending != nil || legendary || typed || mixed || untried || secret || highest != nil
        }

        func accepts(_ entry: Entry, context: RelatedContext) -> Bool {
            let info = entry.info, races = info.races ?? []
            guard owner?.accepts(entry.classes, hero: context.heroClass) ?? true,
                  types.isEmpty || types.contains(entry.card.type),
                  self.races.isEmpty || races.contains("ALL") || !self.races.isDisjoint(with: races),
                  schools.isEmpty || info.school.map(schools.contains) == true,
                  runes.isEmpty || !runes.isDisjoint(with: info.runes ?? ""),
                  words.isEmpty || !words.isDisjoint(with: entry.words),
                  !legendary || info.rarity == "LEGENDARY",
                  !secret || info.tags?.contains("SECRET") == true,
                  !typed || !races.isEmpty,
                  !mixed || races.count > 1 || races.contains("ALL"),
                  !untried || races.contains(where: { !context.played.contains($0) }),
                  attacks.map({ $0(info.attack ?? 0) }) ?? true,
                  ending.map({ entry.card.name.hasSuffix($0) && entry.card.type == "SPELL" }) ?? true else { return false }
            switch cost {
            case .exactly(let values): return values.contains(entry.card.cost)
            case .atLeast(let n): return entry.card.cost >= n
            case .atMost(let n): return entry.card.cost <= n
            case nil: return true
            }
        }
    }
}

/// A cursor over card text with its spaces removed.
private struct Wording {
    var rest: Substring

    enum Effect { case discover, get, put, fill, summon, transform, replace, look, cast, equip, draw }
    static let verbs: [(word: String, effect: Effect)] = [
        ("发现并召唤", .discover), ("发现", .discover),
        ("随机获取", .get), ("获取", .get), ("随机将", .put), ("将", .put), ("用随机的", .fill), ("用随机", .fill),
        ("随机召唤", .summon), ("选择并召唤", .summon), ("召唤并获取", .summon), ("召唤", .summon),
        ("变形成为", .transform), ("替换为", .replace), ("检视", .look),
        ("随机施放", .cast), ("施放", .cast), ("随机装备", .equip), ("装备", .equip), ("抽取", .draw), ("抽", .draw)
    ]
    static let races: [(word: String, tag: String)] = [
        ("野猪人", "QUILBOAR"), ("德莱尼", "DRAENEI"), ("纳迦", "NAGA"), ("图腾", "TOTEM"), ("海盗", "PIRATE"),
        ("恶魔", "DEMON"), ("亡灵", "UNDEAD"), ("鱼人", "MURLOC"), ("机械", "MECHANICAL"), ("龙", "DRAGON"),
        ("元素", "ELEMENTAL"), ("野兽", "BEAST"), ("融合怪", "ALL")
    ]
    static let schools = ["冰霜": "FROST", "火焰": "FIRE", "奥术": "ARCANE", "自然": "NATURE", "神圣": "HOLY", "暗影": "SHADOW", "邪能": "FEL"]
    static let runes: [String: Character] = ["鲜血": "B", "冰霜": "F", "邪恶": "U"]
    /// Some keywords have no tag in the public table, and a few tags are missing.
    /// Both cases are covered by the keywords that open the card text.
    static let keywords: [(word: String, tag: String)] = [
        ("战吼", "BATTLECRY"), ("亡语", "DEATHRATTLE"), ("嘲讽", "TAUNT"), ("突袭", "RUSH"), ("吸血", "LIFESTEAL"),
        ("抉择", "CHOOSE_ONE"), ("扰魔", "ELUSIVE"), ("潜行", "STEALTH"), ("圣盾", "DIVINE_SHIELD"), ("连击", "COMBO"),
        ("过载", "OVERLOAD"), ("复生", "REBORN"), ("巨型", "COLOSSAL"), ("流放", "OUTCAST"), ("可交易", "TRADEABLE"),
        ("冲锋", "CHARGE"), ("风怒", "WINDFURY"), ("剧毒", "POISONOUS"), ("奇闻", "-"),
        ("回溯", "-"), ("裂变", "-"), ("延系", "-"), ("古神", "-")
    ]
    /// Names for a fixed handful of cards, which no field in the table connects.
    static let families: [(word: String, ids: [String])] = [
        ("梦境牌", ["DREAM_01", "DREAM_02", "DREAM_03", "DREAM_04", "DREAM_05"]),
        ("动物伙伴", ["NEW1_032", "NEW1_033", "NEW1_034"]), ("野兽伙伴", ["NEW1_032", "NEW1_033", "NEW1_034"]),
        ("魔网牌", ["MEND_500", "MEND_502", "MEND_504"]), ("休眠的魔种", ["EDR_840t", "EDR_840t1", "EDR_840t2"]),
        ("邪能野兽", ["TLC_446t2", "TLC_446t3", "TLC_446t4"]), ("幸运币", ["GAME_005"]),
        ("荒野之神", ["EDR_430", "EDR_259", "EDR_527", "EDR_895", "EDR_480", "EDR_031", "EDR_819", "EDR_489", "EDR_209", "EDR_421", "EDR_471"])
    ]
    /// 兆示 summons the soldier of the player's class.
    static let soldiers = ["ROGUE": "CATA_158t", "DEMONHUNTER": "CATA_525t", "SHAMAN": "CATA_565t",
                           "WARRIOR": "CATA_580t", "WARLOCK": "CATA_725t", "DEATHKNIGHT": "CATA_780t"]
    /// 灌注 replaces the hero power, again by class.
    static let blessings = ["PALADIN": "EDR_445p", "HUNTER": "EDR_850p", "MAGE": "EDR_851p", "SHAMAN": "EDR_448p",
                            "PRIEST": "EDR_449p", "DRUID": "EDR_847p", "ROGUE": "END_000p", "DEATHKNIGHT": "END_003p"]
    /// The ten listed at https://hearthstone.wiki.gg/wiki/Dark_Gift
    static let gifts = ["EDR_100t", "EDR_100t1", "EDR_100t2", "EDR_100t3", "EDR_100t5", "EDR_100t6", "EDR_100t7", "EDR_100t8", "EDR_100t9", "EDR_100t13"]

    static func leading(_ text: String) -> Set<String> {
        var rest = text.drop { $0.isWhitespace }, found = Set<String>()
        while let word = keywords.first(where: { rest.hasPrefix($0.word) })?.word {
            found.insert(word)
            rest = rest.dropFirst(word.count).drop { $0.isWhitespace || $0.isNumber || "，。：+".contains($0) }
        }
        return found
    }

    /// The phrase for a heading, without the number of cards.
    static func describe(_ phrase: Substring) -> String {
        var reading = Wording(rest: phrase)
        _ = reading.quantity()
        for word in ["随机的", "随机"] where reading.take(word) {}
        return String(reading.rest)
    }

    // MARK: Reading

    mutating func take(_ word: String) -> Bool {
        guard rest.hasPrefix(word) else { return false }
        rest.removeFirst(word.count)
        return true
    }
    mutating func take(from words: [String]) -> String? {
        for word in words where take(word) { return word }
        return nil
    }
    private mutating func attempt<T>(_ read: (inout Wording) -> T?) -> T? {
        let start = rest
        if let value = read(&self) { return value }
        rest = start
        return nil
    }

    private static let digits: [Character: Int] = ["一": 1, "两": 2, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9, "十": 10]
    private mutating func digits() -> Int? {
        let text = rest.prefix { $0.isASCII && $0.isNumber }
        guard let n = Int(text) else { return nil }
        rest.removeFirst(text.count)
        return n
    }
    /// 一张, 全部三张, 另一条, 5张
    mutating func quantity() -> Int? {
        attempt { s in
            _ = s.take("全部")
            _ = s.take("另")
            var n = s.digits()
            if n == nil, let first = s.rest.first, let value = Self.digits[first] { n = value; s.rest.removeFirst() }
            guard let n, let unit = s.rest.first, "张个只条把枚头名位项辆棵颗种".contains(unit) else { return nil }
            s.rest.removeFirst()
            return n
        }
    }
    /// （3） or a plain 3
    private mutating func amount() -> Int? {
        attempt { s in
            guard s.take("（") else { return s.digits() }
            guard let n = s.digits(), s.take("）") else { return nil }
            return n
        }
    }
    private mutating func amounts() -> [Int]? {
        guard var found = amount().map({ [$0] }) else { return nil }
        while let next = attempt({ s in s.take(from: ["，", "、", "和", "或"]) == nil ? nil : s.amount() }) { found.append(next) }
        return found
    }

    private mutating func word() -> String? {
        if let race = Self.races.first(where: { rest.hasPrefix($0.word) })?.word { _ = take(race); return race }
        return take(from: Self.keywords.map(\.word) + Self.schools.keys + Self.runes.keys)
    }
    private mutating func words() -> [String]? {
        guard var found = word().map({ [$0] }) else { return nil }
        while let next = attempt({ s in s.take(from: ["，", "、", "和", "或"]) == nil ? nil : s.word() }) { found.append(next) }
        return found
    }

    private mutating func owner() -> Related.Owner? {
        for (text, owner) in [("任意职业", Related.Owner.anyClass), ("另一职业", .others), ("另一个职业", .others), ("其他职业", .others),
                              ("你的职业", .own), ("你职业", .own), ("任意", .all)] where take(text) {
            _ = take("的")
            return owner
        }
        for (id, name) in HeroClass.all + [("NEUTRAL", "中立")] where take(name) {
            _ = take("的")
            return .named([id])
        }
        return nil
    }

    /// Whether a phrase can stop here, rather than continue with something unknown.
    var isAtEnd: Bool {
        guard let next = rest.first else { return true }
        return "，。；！：（）“”并来以置洗填各和".contains(next)
    }

    private static let heads = ["随从牌", "法术牌", "武器牌", "地标牌", "英雄牌", "光环牌", "面具牌", "符文牌", "奥秘牌", "奥秘",
                                "卡牌", "牌", "随从", "法术", "武器", "地标"]

    /// Reads e.g. 一张具有黑暗之赐的法力值消耗为（3）的随从牌. Nil unless every word is
    /// known, because a list that ignores half of a condition would be wrong.
    mutating func query(attack: Int?) -> Related.Query? {
        var q = Related.Query()
        var said: [String] = []
        var number = 1
        while true {
            if let n = quantity() { number = n; continue }
            if take(from: ["随机的", "随机"]) != nil { q.random = true; continue }
            if take(from: ["临时的", "可用的", "已拼合的", "具有黑暗之赐的", "不同的"]) != nil { continue }
            if let sum = attempt({ s in s.take("消耗总计") ? s.digits().flatMap { s.take("点法力值的") ? $0 : nil } : nil }) { q.cost = .atMost(sum); continue }
            if take("来自过去的") { q.past = true; continue }
            if take("你未使用过的类型的") { q.untried = true; continue }
            if take("具有多类型的") { q.mixed = true; continue }
            if take("不同类型的") { q.typed = true; continue }
            if take("传说") { q.legendary = true; _ = take("的"); continue }
            if let owner = owner() {
                guard q.owner == nil else { return nil }
                q.owner = owner
                continue
            }
            if take(from: ["你的法力值消耗最高的", "你法力值消耗最高的", "法力值消耗最高的"]) != nil { q.highest = 1; continue }
            if take("法力值消耗等同于本随从攻击力的") {
                guard let attack else { return nil }
                q.cost = .exactly([attack])
                q.note = "按本牌原本的 \(attack) 点攻击力列出，攻击力改变后会不同。"
                continue
            }
            if take(from: ["法力值消耗", "消耗"]) != nil {
                let kind = take(from: ["大于或等于", "小于或等于", "为"])
                guard let kind, let values = amounts() else { return nil }
                _ = take("点")
                if take("并休眠") { _ = digits(); guard take("回合") else { return nil } }
                _ = take("并具有黑暗之赐")
                guard take("的") else { return nil }
                q.cost = kind == "为" ? .exactly(values) : kind.hasPrefix("大") ? .atLeast(values[0]) : .atMost(values[0])
                continue
            }
            if take("攻击力为奇数的") { q.attacks = { $0 % 2 == 1 }; continue }
            if take("攻击力为偶数的") { q.attacks = { $0 % 2 == 0 }; continue }
            if take("攻击力为") {
                guard let values = amounts(), take("的") else { return nil }
                q.attacks = { values.contains($0) }
                continue
            }
            if let list = attempt({ s in s.take("具有") ? s.words().flatMap { s.take("的") ? $0 : nil } : nil }) { said += list; continue }
            if let list = words() {
                said += list
                // 一条龙: the type itself stands for the minion.
                if isAtEnd, list.allSatisfy({ word in Self.races.contains { $0.word == word } }) {
                    q.types = ["MINION"]
                    return resolve(said, head: "随从", into: &q, number: number) ? q : nil
                }
                continue
            }
            guard let head = take(from: Self.heads) else { return nil }
            // 野兽牌，龙牌和鱼人牌各一张
            if head == "牌", !said.isEmpty, let more = attempt({ s -> [String]? in
                var more: [String] = []
                while s.take(from: ["，", "和", "或"]) != nil {
                    guard let word = s.word(), s.take("牌") else { return nil }
                    more.append(word)
                }
                return more.isEmpty || !s.rest.hasPrefix("各") ? nil : more
            }) { said += more }
            // 三张随机传说随从牌的1/1的复制
            _ = attempt { s -> Bool? in
                guard s.take("的"), s.digits() != nil, s.take("/"), s.digits() != nil, s.take("的复制") else { return nil }
                return true
            }
            return isAtEnd && resolve(said, head: head, into: &q, number: number) ? q : nil
        }
    }

    private func resolve(_ said: [String], head: String, into q: inout Related.Query, number: Int) -> Bool {
        if q.highest != nil { q.highest = number }
        switch head {
        case "随从牌", "随从": q.types = ["MINION"]
        case "法术牌", "法术": q.types = ["SPELL"]
        case "武器牌", "武器": q.types = ["WEAPON"]
        case "地标牌", "地标": q.types = ["LOCATION"]
        case "英雄牌": q.types = ["HERO"]
        case "奥秘牌", "奥秘": q.secret = true
        case "光环牌": q.ending = "光环"
        case "面具牌": q.ending = "面具"
        default: break
        }
        for word in said {
            if head == "符文牌" {
                guard let rune = Self.runes[word] else { return false }
                q.runes.insert(rune)
            } else if let race = Self.races.first(where: { $0.word == word }) {
                q.races.insert(race.tag)
            } else if let school = Self.schools[word], head != "随从牌", head != "随从" {
                q.schools.insert(school)
            } else if Self.keywords.contains(where: { $0.word == word }) {
                q.words.insert(word)
            } else { return false }
        }
        return head != "符文牌" || !q.runes.isEmpty
    }

    // MARK: Names

    /// Skips 两个3/6并具有嘲讽的 before a name and returns the cost, attack and health.
    mutating func lead() -> (cost: Int?, stats: (Int, Int)?) {
        var cost: Int?, stats: (Int, Int)?
        while true {
            if quantity() != nil || take(from: ["随机的", "随机", "临时的", "传说", "“"]) != nil { continue }
            if let n = attempt({ s in s.take("法力值消耗为") ? s.amount().flatMap { s.take("的") ? $0 : nil } : nil }) { cost = n; continue }
            if let found = attempt({ s -> (Int, Int)? in
                guard let a = s.digits(), s.take("/"), let b = s.digits() else { return nil }
                if s.take("并") {
                    guard let end = s.rest.firstIndex(of: "的"), s.rest[..<end].count <= 12 else { return nil }
                    s.rest = s.rest[end...]
                }
                return s.take("的") ? (a, b) : nil
            }) { stats = found; continue }
            return (cost, stats)
        }
    }

    /// The longest known name here. A type or keyword is a description, not a name.
    mutating func name(where known: (String) -> Bool) -> String? {
        for length in stride(from: min(12, rest.count), through: 2, by: -1) {
            let text = String(rest.prefix(length))
            guard known(text), text != "复制", !Self.races.contains(where: { $0.word == text }),
                  !Self.keywords.contains(where: { $0.word == text }) else { continue }
            let start = rest
            rest.removeFirst(length)
            if !isAtEnd { _ = take("牌") } // 疾疫牌
            if isAtEnd { return text }
            rest = start
        }
        return nil
    }
}
