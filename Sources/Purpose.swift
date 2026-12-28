import Foundation

/// What a card is good for, read from its Chinese text, for players who don't
/// know every card by name. A card can have several purposes.
enum Purpose: Int, CaseIterable, Sendable {
    case single, sweep, reach, disrupt, taunt, heal, rush, summon, buff, weapon, cards, mana, other

    var name: String {
        switch self {
        case .single: return "打掉一个随从"
        case .sweep: return "清掉一片随从"
        case .reach: return "打对手英雄"
        case .disrupt: return "限制对手"
        case .taunt: return "有嘲讽"
        case .heal: return "回血或护甲"
        case .rush: return "突袭或冲锋"
        case .summon: return "多召唤随从"
        case .buff: return "强化自己的牌"
        case .weapon: return "装备武器"
        case .cards: return "抽牌或拿牌"
        case .mana: return "省费或加水晶"
        case .other: return "其他"
        }
    }
    /// Purposes that belong together are listed together.
    static let families: [[Purpose]] = [[.single, .sweep, .reach, .disrupt], [.taunt, .heal], [.rush, .summon, .buff, .weapon], [.cards, .mana], [.other]]

    /// Main thread only. Reading a text takes a while when there are thousands.
    private static var known: [String: Set<Purpose>] = [:]
    static func forget() { known = [:] }

    /// A minion that is summoned instead of played skips its Battlecry.
    static func of(_ card: Card, _ info: CardInfo, summoned: Bool = false) -> Set<Purpose> {
        let key = summoned ? card.id + "*" : card.id
        if let found = known[key] { return found }
        let found = Set(reasons(card, info, summoned: summoned).keys)
        known[key] = found
        return found
    }

    private static func rule(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern) }
    private static let amount = #"造成(\d+|[一二两三四五六七八九十]|X|等量|双倍|等同于[^，。]{1,18})点?的?伤害"#
    /// Damage without a target can go anywhere.
    private static let free = #"(^|[：，）]|并|便|则|再|可以|能|随机|或者)"# + amount + #"(?!，?(并)?(随机)?分配到)"#
    private static let rules: [(Purpose, NSRegularExpression)] = [
        (.sweep, rule(#"对所有(?!友方)[^，：]{0,14}(随从|敌人|角色)[^，]{0,3}造成"#)),
        (.sweep, rule(#"对(两|三|四|五|\d)[个名][^，：]{0,8}(随从|敌人)[^，]{0,3}造成"#)),
        (.sweep, rule(#"伤害，?(并)?(随机)?分配到所有(?!友方)"#)),
        (.sweep, rule(#"(消灭|吃掉|移除)(战场上)?(所有|两个|三个)(?!友方|你)"#)),
        (.sweep, rule(#"(将|使)(所有|每个)(敌方|其他)?随从[^。]{0,14}(变形|变为|变成|移回|洗入|失去)"#)),
        (.sweep, rule(#"所有(敌方|其他)?随从[^。]{0,10}(-\d|获得-)(?!\d*攻击力)"#)),
        (.sweep, rule(#"(及其|和其|其|目标)相邻的?(敌方)?随从[^。]{0,3}造成"#)),
        (.sweep, rule(#"最左边和最右边的随从造成|攻击(两个|三个|所有)(敌方|其他)随从|消灭你的对手[^。]{0,12}随从|消灭其中"#)),
        (.sweep, rule(#"对敌人施放|向敌人射出"#)),
        (.single, rule(#"对(一个|该|目标|其|攻击者)[^，：]{0,14}(随从|敌人|角色)?[^，]{0,3}造成"#)),
        (.single, rule(free)),
        (.single, rule(#"(?<!攻击并)消灭(一个|该|目标|攻击力最[高低]的|生命值最[高低]的)(?!友方|随从后)[^，。]{0,24}"#)),
        (.single, rule(#"随机消灭(一个)?(?!友方|两|三|所有)[^，。]{0,6}随从"#)),
        (.single, rule(#"(将|使)一个(随机)?(?!友方)[^，。]{0,8}(随从|敌人)[^，。]{0,4}(变形|移回|洗入|置于)"#)),
        (.single, rule(#"攻击一个(敌方随从|敌人)|将(?!所有友方|你的|相邻)[^。]{1,10}随从变形|对一个敌人施放"#)),
        (.single, rule(#"(夺取|获得)[^，。]{0,26}控制权|与其战斗|囚禁一个敌方随从"#)),
        (.single, rule(#"当一个敌方随从[^。]{0,12}将其(移回|变形|消灭)"#)),
        (.single, rule(#"(一个|(?<!所有)敌方)随从的?[^。]{0,8}(生命值|属性值)变为1(?!\d)"#)),
        (.single, rule(#"对生命值最[高低]的敌人造成"#)),
        (.single, rule(#"一个(敌方)?随从[^。]{0,10}(-\d|获得-)"#)),
        (.reach, rule(#"对(一个)?敌人施放|命中敌方英雄|向敌人射出|对生命值最[高低]的敌人造成|敌方英雄的生命值砍半"#)),
        (.reach, rule(free)),
        (.reach, rule(#"对(敌方英雄|所有敌人|一个敌人|敌人|你的对手|对手|所有(其他)?角色)[^，]{0,3}造成"#)),
        (.reach, rule(#"分配到所有(敌人|敌方角色|其他角色|角色)"#)),
        (.reach, rule(#"你的(英雄|武器)(?!攻击)[^。]{0,20}(获得|拥有)[^。]{0,16}攻击力"#)),
        (.heal, rule(#"(?<!被)恢复(?!过|的)[^，。]{0,14}生命值|治疗效果恢复的"#)),
        (.heal, rule(#"(?<!每当你|在你)获得[^，。]{0,14}(护甲值|生命值上限)"#)),
        (.heal, rule(#"你的英雄(?!技能)[^。]{0,6}(获得|拥有)[^。]{0,4}(圣盾|免疫|生命值)|你的英雄免疫|你的?英雄的生命值变为"#)),
        (.heal, rule(#"(获得|拥有|具有)[^。]{0,10}吸血"#)),
        (.taunt, rule(#"^嘲讽($|，)"#)),
        (.taunt, rule(#"(获得|拥有|选择|(?<!随)从)[^。]{0,16}嘲讽"#)),
        (.taunt, rule(#"(召唤|复活为|转换为)[^。]{0,30}嘲讽"#)),
        (.rush, rule(#"(获得|拥有|(?<!随)从)[^。]{0,16}(突袭|冲锋)"#)),
        (.rush, rule(#"(召唤|复活为)[^。]{0,24}具有[^。]{0,8}(突袭|冲锋)"#)),
        (.summon, rule(#"(?<!当你|在你|对手)召唤(?!的|过|时|一个随从时)"#)),
        (.summon, rule(#"(填满你的面板|复活|兆示|置入战场|抽到时召唤|卧底小鬼置入敌方牌库)"#)),
        (.cards, rule(#"(?<![每当在你]|到你|对手)抽(取)?(一|两|二|三|四|五|六|\d|X|你|牌|野兽|数量|等|出|法力值|其中|邦桑迪)|你抽取你"#)),
        (.cards, rule(#"(?<!在你)(发现|获取|拼装|制造)(?!的|过|时|一只)|获得(一|两|三|\d)张|使用你牌库顶|填满你的手牌|复制你手牌中"#)),
        (.cards, rule(#"(置入|移回|加入|返回|回到)(你的)?手牌"#)),
        (.buff, rule(#"(使|让|令)(?!用|你的对手|敌方|所有敌方|一个敌方|本随从|所有敌人|你的英雄|你的武器|对应|每个玩家|双方)[^。]{0,26}(获得|拥有|具有)(?!-)[^。]{0,16}(\+\d|圣盾|风怒|突袭|冲锋|吸血|剧毒|嘲讽|潜行|扰魔|复生|免疫|属性值|攻击力|法术伤害|额外效果)"#)),
        (.buff, rule(#"(你的|友方|相邻的)[^，。]{0,10}(随从|元素|野兽|图腾|鱼人|龙|机械|恶魔|海盗|亡灵|纳迦)[^，。以]{0,4}(获得|拥有|具有)"#)),
        (.buff, rule(#"法术伤害\+\d|属性值翻倍|友方随从的[^。]{0,10}变为|(你的|友方)[^，。]{0,6}(造成的伤害(增加|翻倍)|额外造成)|你召唤的[^。]{0,8}属性值变为"#)),
        (.weapon, rule(#"装备(一|两)?把"#)),
        (.mana, rule(#"(获得|复原|解锁|多出)[^。]{0,14}法力水晶|摧毁你的一个法力水晶|将你的法力值变为"#)),
        (.mana, rule(#"(你的下|你手牌|你牌库|你的手牌|你每张手牌|你每个回合|你的[^，。]{0,8}(牌|法术|技能)|(施放|使用)的下一[个张])[^，。]{0,16}法力值消耗[^。]{0,16}(减少|变为|降低|为（)"#)),
        (.mana, rule(#"手牌(中[^。]{0,22}|的?)法力值消耗[^。]{0,8}(减少|变为|降低)"#)),
        (.mana, rule(#"幸运币|法力值上限|而非法力值|(克苏恩|死亡之翼|古神)的法力值消耗减少"#)),
        (.disrupt, rule(#"(?<!被|已)冻结(?!本随从|的)"#)),
        (.disrupt, rule(#"(?<!被)沉默(?!的)"#)),
        (.disrupt, rule(#"(摧毁|消灭)(?!你)[^。]{0,16}(武器|地标|(敌方|对手的?|玩家)牌库)|使所有敌方随从获得-\d攻击力"#)),
        (.disrupt, rule(#"(对手|敌方|敌人)[^。]{0,16}(消耗[^。]{0,8}增加|弃|无法|不能)|使对应玩家过载|使一个(敌方)?随从休眠"#)),
        (.disrupt, rule(#"(使|让|令)(你的|你)?对手(?!获得[两二三]根|[^。]{0,24}减少)"#)),
        (.disrupt, rule(#"(洗入|置入|置于)(你的|你)?对手的?(牌库|手牌)"#)),
        (.disrupt, rule(#"偷取(?!1点生命值)|(弃掉|摧毁|洗入|检视|移除|吞食)[^。]{0,10}(对手的?|敌方)[^，。]{0,3}(手牌|牌库)"#)),
        (.disrupt, rule(#"反制该|所有[^。]{0,6}消耗增加|双方玩家[^。]{0,4}弃|将对手的[^。]{0,8}洗入"#))
    ]
    private static let marks: [(Purpose, Set<String>)] = [
        (.heal, ["LIFESTEAL"]), (.taunt, ["TAUNT"]), (.rush, ["RUSH", "CHARGE"]), (.single, ["POISONOUS"]), (.summon, ["COLOSSAL"])
    ]

    /// Cards whose wording the rules can't follow.
    private static let special: [String: [Purpose]] = [
        "TLC_483": [.mana], // 宝库闯入者
        "TIME_707": [.mana], // 平行现实
        "TLC_463": [.disrupt], // 雷兹迪尔
        "TIME_036": [.disrupt] // 王室线人
    ]

    /// Also says which words decided it, for checks.
    static func reasons(_ card: Card, _ info: CardInfo, summoned: Bool = false) -> [Purpose: String] {
        var found: [Purpose: String] = [:]
        for (purpose, tags) in marks where info.tags?.contains(where: tags.contains) == true { found[purpose] = "#" }
        if card.type == "WEAPON" { found[.weapon] = "#" }
        if card.type == "HERO" { found[.heal] = "#" }
        let text = Related.oneLine(info.text).filter { !$0.isWhitespace }
        for part in text.split(whereSeparator: { "。！；？".contains($0) }) {
            let line = String(part), all = NSRange(line.startIndex..., in: line)
            if summoned, line.contains("战吼"), !line.contains("亡语") { continue }
            for (purpose, rule) in rules where found[purpose] == nil || found[purpose] == "#" {
                guard let match = rule.firstMatch(in: line, range: all), let range = Range(match.range, in: line) else { continue }
                // A card that only talks about itself costing less doesn't ramp.
                if purpose == .mana, line.contains("本牌的法力值消耗") || line.range(of: "对手的手牌|对手.*增加", options: .regularExpression) != nil { continue }
                if purpose == .summon, line.range(of: "对手[^，]{0,12}召唤", options: .regularExpression) != nil { continue }
                if purpose == .cards, line.hasPrefix("使你的对手") || line.hasPrefix("战吼：使你的对手") { continue }
                // The new body belongs to the enemy, so its Taunt is no help.
                if purpose == .taunt || purpose == .buff, line.contains("使一个随从变形") { continue }
                found[purpose] = String(line[range])
            }
        }
        for purpose in special[card.id.replacingOccurrences(of: "CORE_", with: "")] ?? [] { found[purpose] = "*" }
        if found.isEmpty { found[.other] = "" }
        return found
    }
}

/// The cards of a list that are good for the same thing.
struct PurposeShare: Equatable {
    let purpose: Purpose
    let cards: [Card]
    /// Of seeing at least one of them, or simply their share if there is no choice.
    let chance: Double
    var percent: String { chance < 0.005 ? "<1%" : "\(Int((chance * 100).rounded()))%" }
}

extension RelatedGroup {
    /// Too many names to read through during a turn.
    var isLong: Bool { way != .known && cards.count > 12 }
    var offersThree: Bool { way == .three || way == .types }

    func shares(_ details: CardDetails) -> [[PurposeShare]] {
        let all = cards
        var uses: [Card: Set<Purpose>] = [:]
        for card in all { uses[card] = details.lookup(card).map { Purpose.of(card, $0, summoned: summoned) } ?? [.other] }
        return Purpose.families.map { family in
            family.compactMap { purpose in
                let found = all.filter { uses[$0]!.contains(purpose) }
                guard !found.isEmpty else { return nil }
                let chance: Double
                switch way {
                case .three: chance = Self.atLeastOne(found.count, of: all.count)
                case .types:
                    chance = Self.atLeastOne(sections.map { section in
                        Double(section.cards.filter { uses[$0]!.contains(purpose) }.count) / Double(section.cards.count)
                    })
                case .random, .known: chance = Double(found.count) / Double(all.count)
                }
                return PurposeShare(purpose: purpose, cards: found, chance: chance)
            }
        }.filter { !$0.isEmpty }
    }
    /// Only the cards for one purpose, in the same order.
    func part(_ share: PurposeShare) -> RelatedGroup {
        let wanted = Set(share.cards)
        let rest = sections.compactMap { section -> Section? in
            let cards = section.cards.filter(wanted.contains)
            return cards.isEmpty ? nil : Section(title: section.title, cards: cards)
        }
        return RelatedGroup(title: share.purpose.name, phrase: "\(share.cards.count) 张", scope: "", sections: rest,
                            note: way == .types ? note : nil, way: way, summoned: summoned)
    }

    /// Three different cards are offered, and each of them is equally likely.
    static func atLeastOne(_ wanted: Int, of total: Int) -> Double {
        var none = 1.0
        for i in 0..<min(3, total) { none *= Double(max(0, total - wanted - i)) / Double(total - i) }
        return 1 - none
    }
    /// One card for each type, three types are offered. Takes the share of wanted cards in each type.
    static func atLeastOne(_ parts: [Double]) -> Double {
        let picks = min(3, parts.count)
        // Sums over all choices of 0, 1, 2 and 3 types: with none of the wanted cards, and in total.
        var none = [1.0, 0, 0, 0], all = [1.0, 0, 0, 0]
        for part in parts {
            for i in stride(from: 3, to: 0, by: -1) {
                none[i] += none[i-1] * (1 - part)
                all[i] += all[i-1]
            }
        }
        return 1 - none[picks] / all[picks]
    }
}
