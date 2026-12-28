import Foundation

/// swiftc -swift-version 5 -O Sources/{Models,Catalog,CardDetails,Engine,LogFeed,Stats,Storage,Related,Purpose,Lethal}.swift Tests/LethalCheck.swift -o /tmp/LethalCheck
/// /tmp/LethalCheck [Logs folder]
/// Checks what either side can do to the other hero, against card texts, made-up boards and real games. Logs are only read.
@main
enum LethalCheck {
    static var catalog: Catalog!
    static var details: CardDetails!
    static var pool: [Card] = []

    static func check(_ ok: Bool, _ message: @autoclosure () -> String, line: UInt = #line) {
        if ok { return }
        print("Failed:", message(), "line", line)
        exit(1)
    }

    static func main() throws {
        catalog = try Catalog(url: URL(fileURLWithPath: "Resources/cards.tsv"))
        details = CardDetails(url: URL(fileURLWithPath: "Resources/details.json"))
        pool = Related(catalog: catalog, details: details).pool
        texts()
        reach()
        threat()
        board()
        order()
        halves()
        everyWay()
        if let path = CommandLine.arguments.dropFirst().first { try logs(URL(fileURLWithPath: path)) }
    }

    static func text(_ id: String) -> String? { details.text(id) }
    static func card(_ name: String, line: UInt = #line) -> Card {
        let found = pool.first { $0.name == name } ?? catalog.all.first { $0.name == name && ($0.id.hasPrefix("JAIL_") || $0.id.hasPrefix("CORE_")) }
        check(found != nil, "No card called \(name)", line: line)
        return found!
    }

    // MARK: Card texts

    /// Every card in Standard whose damage is counted, read by hand. New cards make this fail first.
    /// A: to a target, H: to the hero, E: to all enemies, M: to all minions of theirs, R: to that many others at random (H: maybe the hero), D: destroys.
    /// L: could spoil what follows. C: changes into a minion.
    static func read(_ burn: Burn) -> String {
        var parts: [String] = []
        if burn.aim > 0 { parts.append("\(burn.aim)A") }
        if burn.destroys { parts.append("D") }
        for (n, sign) in [(burn.face, "H"), (burn.wide, "E"), (burn.pack, "M")] where n > 0 { parts.append("\(n)\(sign)") }
        if let few = burn.few { parts.append("\(few.damage)R\(few.count)" + (few.hero ? "H" : "")) }
        return parts.joined(separator: "+") + (burn.last ? "L" : "") + (burn.changes ? "C" : "")
    }
    static func texts() {
        let heroes = [
            "嫁祸诀窍": "1A", "激寒急流": "2A+1R1", "奥术涌流": "4A+2E", "希尔瓦娜斯的胜利": "3A", "寒冰箭": "3A", "火球术": "6A", "火元素": "4A",
            "奉献": "2E", "愤怒之锤": "3A", "精灵弓箭手": "1A", "奥术射击": "2A", "闪电箭": "3A", "毒刃": "1A", "吸血蚊": "3H", "冰霜巨龙之怒": "5A",
            "恶魔来袭": "3A", "虚空碎片": "4A", "火羽凤凰": "3A", "喷吐火焰": "4A", "月亮井": "4E", "感染吐息": "2A", "不测之变": "2A", "发挥优势": "1A",
            "协作火花": "3A", "灼烧之风": "3AL", "影焰晕染": "2A", "熔炼黄金": "4AC", "宇宙具象": "2A", "冷酷严冬": "2E", "精确射击": "3A",
            "游侠将军希尔瓦娜斯": "2E", "时间停滞": "3A", "潮起潮落": "3A", "先行打击": "3A", "奥术弹幕": "3A+2R2H", "炽火缠身": "3A", "封冻沉眠": "4A",
            "乘风浮龙": "5A", "怒袭": "3A", "快速射击": "3A", "饥渴洞窟": "2A", "虚渺延火": "3A", "击伤猎物": "1A", "符文宝珠": "2A", "污亵": "2E"
        ]
        // These can only clear the way. Those that could spoil what follows (L) are of no use for that, so they aren't listed.
        let minions = [
            "灵界打击": "6A", "娜塔莉·塞林": "D", "劫持": "3A", "刺杀": "D", "猛击": "2A", "冷暗虚空": "4A", "冰霜打击": "3A", "神圣新星": "2M", "眼棱": "3A",
            "乱翻库存": "3A", "刀扇": "1M", "虚空冲击": "3A", "神圣惩击": "3A", "永时困苦": "1A", "饮血术": "3A", "拉特维亚护甲师": "2A", "死亡缠绕": "1A",
            "试验演示": "4M", "吸取灵魂": "3A", "斩杀": "D", "害虫克星": "6A", "新生闪电": "5A", "诛灭暴君": "D", "通窍": "4A", "无拘之魂": "D", "灵魂联结": "3A",
            "静电震击": "1A", "阳炎清算": "1M", "风暴怒火": "2MC", "烈焰风暴": "5M", "新月祈愿": "6A", "石头穴居人": "6A", "暴风雪": "2M", "灵魂虹吸": "D",
            "闪电风暴": "3M", "力量展现": "3A", "初始之火": "2A"
        ]
        var found: [[String: String]] = [[:], [:]]
        for card in pool {
            let words = (text(card.id) ?? "").filter { !$0.isWhitespace }
            guard let burn = Burn(words, kind: card.type) else { continue }
            let spares = words.range(of: "^[^造消]*(对(一个[^。，]*|所有敌方)随从造成|消灭一个[^。，]*随从)", options: .regularExpression) != nil
            if !(spares && burn.last) { found[spares ? 1 : 0][card.name] = read(burn) }
        }
        for (found, known) in zip(found, [heroes, minions]) {
            let odd = Set(found.keys).union(known.keys).filter { found[$0] != known[$0] }
            check(odd.isEmpty, "Read differently: \(odd.map { "\($0) \(found[$0] ?? "-") \(known[$0] ?? "-")" })")
        }

        // What isn't certain gives nothing, however much it looks like damage.
        for (text, kind) in [
            ("造成5点伤害，随机分配到所有敌人身上。", "SPELL"), ("战吼：造成3点伤害，分配到所有敌人身上。", "MINION"), ("随机对一个敌人造成5点伤害。", "SPELL"),
            ("对一个友方随从造成4点伤害。", "SPELL"), ("对一个未受伤的随从造成2点伤害。", "SPELL"), ("对一个随从及所有相同类型的其他随从造成3点伤害。", "SPELL"),
            ("消灭一个友方随从。", "SPELL"), ("消灭一个攻击力大于或等于5的随从。", "SPELL"), ("对所有随从造成4点伤害。", "SPELL"), ("连击：造成3点伤害。", "SPELL"), ("战吼：如果你装备着武器，造成2点伤害。", "MINION"),
            ("亡语：对敌方英雄造成2点伤害。", "MINION"), ("战吼：造成等同于本随从攻击力的伤害。", "MINION"), ("造成4点伤害。", "MINION"),
            ("造成4点伤害。", "WEAPON"), ("在你的回合结束时，对敌方英雄造成4点伤害。", "MINION"), ("抉择：对敌方英雄造成4点伤害；或者召唤两只狼。", "SPELL"),
            ("奥秘：当你的英雄受到攻击，对所有敌人造成2点伤害。", "SPELL"), ("对生命值最低的敌人造成5点伤害，触发两次。", "SPELL"), ("", "SPELL")
        ] { check(Burn(text, kind: kind) == nil, "Counted \(text)") }
        check(Burn("已裂变\n造成4点\n伤害。", kind: "SPELL") == Burn("造成4点伤害。", kind: "SPELL"), "Line breaks and keywords")
        // Later parts only count if they happen in any case.
        for (text, expected) in [
            ("造成4点伤害。对所有敌人造成2点伤害。", "4A+2E"), ("造成4点伤害，并对敌方英雄造成2点伤害。", "4A+2H"), ("对一个随从造成4点伤害，对敌方英雄造成2点伤害。", "4A+2H"),
            ("对所有敌方随从造成4点伤害。对敌方英雄造成3点伤害。", "3H+4M"), ("造成4点伤害。如果该随从死亡，对所有敌人造成2点伤害。", "4A"),
            ("造成4点伤害。连击：对所有敌人造成2点伤害。", "4A"), ("造成4点伤害。对所有敌人造成2点伤害，随机分配。", "4AL"), ("造成4点伤害。对所有随从造成2点伤害。", "4AL"),
            ("造成4点伤害。随机对一个敌人造成2点伤害。", "4A"), ("消灭一个随从，随机召唤一个法力值消耗相同的随从来替换它。", "DL"),
            ("对一个随从造成5点伤害。如果该随从死亡，则为敌方英雄恢复5点生命值。", "5AL"), ("消灭一个敌方随从。延系：对所有随从造成2点伤害。", "DL")
        ] {
            let found = Burn(text, kind: "SPELL").map(read)
            check(found == expected, "\(text) \(found ?? "-")")
        }
        // Hero powers say what they are first. Those of the hunter need no target.
        for (id, damage, aimed) in [("HERO_08bp", 1, true), ("HERO_05bp", 2, false)] {
            let burn = Burn(text(id) ?? "", kind: "HERO_POWER")
            check(burn?.aim == (aimed ? damage : 0) && burn?.face == (aimed ? 0 : damage) && burn?.splash == false, "Hero power \(id)")
        }
        for id in ["HERO_01bp", "HERO_06bp", "HERO_07bp"] { check(Burn(text(id) ?? "", kind: "HERO_POWER") == nil, "Hero power \(id)") }
        print("Texts of \(found[0].count) damaging cards passed, and of \(found[1].count) for minions only")
    }

    // MARK: Made-up numbers

    static func side(_ health: Int, immune: Bool = false, shielded: Bool = false, secrets: Int = 0, taunt: Bool = false, _ inPlay: [String] = []) -> Combat.Side {
        Combat.Side(health: health, immune: immune, shielded: shielded, secrets: secrets, taunt: taunt, inPlay: inPlay.map { $0.contains("_") ? $0 : card($0).id })
    }
    static func hit(_ damage: Int, times: Int = 1, _ name: String = "火元素") -> Combat.Attack {
        Combat.Attack(entityID: 1, card: card(name), damage: damage, times: times)
    }
    static func move(_ name: String, _ cost: Int? = nil, hitsHero: Bool = true, bonus: Int = 0, charge: Int? = nil, counter: Int = 3) -> Combat.Move {
        let card = card(name)
        return Combat.Move(entityID: 1, card: card, kind: card.type, cost: cost ?? card.cost, hitsHero: hitsHero, spellDamage: bonus,
                           strike: charge.map { Combat.Attack(entityID: 1, card: card, damage: $0, times: 1) }, counter: counter)
    }

    static func power(_ id: String, hitsHero: Bool = true) -> Combat.Move {
        Combat.Move(entityID: 1, card: catalog.card(id: id)!, kind: "HERO_POWER", cost: 2, hitsHero: hitsHero, spellDamage: 0, strike: nil, counter: 0)
    }

    static func reach() {
        func ours(_ expected: Int, _ note: Lethal.Note? = nil, foe: Combat.Side = side(30), me: Combat.Side = side(30), attacks: [Combat.Attack] = [],
                  hand moves: [Combat.Move] = [], mana: Int = 10, power: Int = 0, lasting: Int = 0, room: Int = 7, deck: Int = 10, strangers: Int = 0, settled: Bool = true, line: UInt = #line) {
            let combat = Combat(mine: me, theirs: foe, isOurTurn: true, threat: [], attacks: attacks, moves: moves, mana: mana, spellDamage: power,
                                lastingSpellDamage: lasting, room: room, deckCount: deck, strangers: strangers, isSettled: settled)
            let found = Lethal(combat, text: text).ours
            check(found == Lethal.Line(damage: expected, health: foe.health, note: note ?? .short(foe.health - expected)), "\(String(describing: found))", line: line)
        }
        // Attacks
        ours(0)
        ours(9, attacks: [hit(2), hit(7)])
        ours(8, attacks: [hit(4, times: 2)])
        ours(9, .enough, foe: side(9), attacks: [hit(2), hit(7)])
        ours(9, .short(1), foe: side(10), attacks: [hit(2), hit(7)])
        ours(0, me: side(30, ["活体疫病"]), attacks: [hit(8, "活体疫病")]) // shuffles cards instead
        ours(8, attacks: [hit(8, "活体疫病")]) // silenced

        // Cards that the mana is enough for
        ours(6, hand: [move("火球术"), move("寒冰箭")], mana: 5)
        ours(9, hand: [move("火球术"), move("寒冰箭")], mana: 6)
        ours(9, hand: [move("火元素"), move("寒冰箭"), move("闪电箭"), move("闪电箭")], mana: 7) // three small ones rather than a big one
        ours(0, hand: [move("火球术", hitsHero: false)])
        ours(2, hand: [move("奉献", hitsHero: false)]) // nothing to aim
        ours(0, .short(30), foe: side(30, immune: true), hand: [move("奉献", hitsHero: false)])
        ours(3, hand: [move("军情七处特工"), move("寒冰箭")]) // a condition isn't counted
        // A price that has gone down may be meant for one card only.
        ours(6, hand: [move("火球术", 2), move("寒冰箭", 0)], mana: 2)
        ours(9, hand: [move("火球术", 2), move("寒冰箭", 2)], mana: 4)
        ours(9, hand: [move("火球术", 2), move("寒冰箭", 0)], mana: 4)

        // Spell Damage
        ours(7, hand: [move("火球术")], power: 1)
        ours(4, hand: [move("火元素")], power: 1)
        ours(11, hand: [move("火球术"), move("寒冰箭")], power: 1, lasting: 1)
        ours(10, hand: [move("火球术"), move("寒冰箭")], power: 1) // may be used up by the first
        ours(12, hand: [move("火球术", bonus: 2), move("寒冰箭", bonus: 1)])
        ours(10, me: side(30, ["狂野炎术师"]), hand: [move("火球术"), move("寒冰箭")], power: 1, lasting: 1) // kills whoever provides it

        // Minions from the hand
        ours(3, hand: [move("吸血蚊", hitsHero: false)])
        ours(0, hand: [move("吸血蚊", hitsHero: false)], room: 0)
        ours(4, hand: [move("火元素", 1), move("火元素", 1)], mana: 6, room: 1)
        ours(5, hand: [move("突牙", charge: 5)])
        ours(8, hand: [move("末日守卫", charge: 5), move("寒冰箭")]) // which it might discard, so that goes first
        ours(0, me: side(30, ["典狱官玛维"]), hand: [move("突牙", charge: 5)])
        ours(0, hand: [move("活体疫病", charge: 6)])

        // Cards that change or get lost on the way
        ours(8, hand: [move("熔炼黄金"), move("熔炼黄金")])
        ours(4, hand: [move("熔炼黄金", counter: 1), move("熔炼黄金", counter: 1)])
        ours(9, hand: [move("灼烧之风"), move("火球术")]) // discards at the end
        ours(3, hand: [move("灼烧之风"), move("灼烧之风")])
        ours(3, me: side(30, ["混沌祈求者"]), hand: [move("寒冰箭"), move("闪电箭")])
        ours(6, me: side(4), hand: [move("愤怒之锤"), move("寒冰箭")])
        ours(3, me: side(4), hand: [move("愤怒之锤"), move("毒刃")]) // drawing two cards could hurt
        ours(4, hand: [move("愤怒之锤"), move("毒刃")])
        ours(3, hand: [move("愤怒之锤"), move("毒刃")], deck: 0)

        // The other side
        ours(9, .secret, foe: side(6, secrets: 1), attacks: [hit(9)])
        ours(9, .short(1), foe: side(10, secrets: 1), attacks: [hit(9)])
        ours(3, .short(3), foe: side(6, shielded: true), attacks: [hit(3), hit(7)])
        ours(9, .unsure, foe: side(6, ["埃辛诺斯壁垒"]), attacks: [hit(9)])
        ours(9, .enough, foe: side(6, ["死亡金属骑士", "裂隙屠夫"]), attacks: [hit(9)])
        ours(6, .unsure, foe: side(6, ["尸魔花"]), attacks: [hit(6)])
        // A dying minion might bring health back.
        ours(8, .unsure, foe: side(8, ["下水道小鬼"]), attacks: [hit(6)], hand: [move("奉献", hitsHero: false)])
        ours(9, .enough, foe: side(9, ["下水道小鬼"]), attacks: [hit(6)], hand: [move("寒冰箭")])
        ours(9, Lethal.Note.none, foe: side(6), attacks: [hit(9)], settled: false)

        // The hero power needs mana like any card, but isn't one.
        ours(4, hand: [power("HERO_08bp"), move("寒冰箭")], mana: 4)
        ours(3, hand: [power("HERO_08bp"), move("寒冰箭")], mana: 3)
        ours(2, hand: [power("HERO_05bp", hitsHero: false)])
        ours(3, me: side(30, ["混沌祈求者"]), hand: [power("HERO_08bp"), move("毒刃"), move("奉献", hitsHero: false)])

        // Our own cards that set something off in between, e.g. a minion whose death brings armor or a taunt.
        let armored = side(6, ["硬壳甲虫"])
        ours(6, .unsure, foe: armored, me: side(30, ["怒袭甲龙"]), hand: [move("怒袭"), move("怒袭")])
        ours(6, .enough, foe: armored, hand: [move("怒袭"), move("怒袭")])
        ours(6, .enough, foe: side(6, ["裂隙屠夫"]), me: side(30, ["怒袭甲龙"]), hand: [move("怒袭"), move("怒袭")])
        ours(6, .unsure, foe: armored, me: side(30, ["扫页疾风"]), hand: [move("火羽凤凰"), move("火羽凤凰")])
        ours(6, .unsure, foe: armored, me: side(30, ["亵渎之矛"]), attacks: [hit(3, times: 2, "亵渎之矛")])
        ours(6, .unsure, foe: armored, me: side(30, ["BE_055t"]), attacks: [hit(3, times: 2)]) // casts a spell after each attack
        ours(0, me: side(30, ["活化狂战士"]), hand: [move("突牙", charge: 5)]) // hurt before it attacks

        // A shield takes the bonus of the spell as well, and some take three hits.
        ours(0, .short(2), foe: side(2, shielded: true), hand: [move("寒冰箭")], power: 2)
        ours(7, .short(1), foe: side(8, shielded: true), hand: [move("火球术"), move("火球术")], power: 1, lasting: 1)
        ours(6, .unsure, foe: side(6, shielded: true, ["坚韧的托雷斯"]), hand: [move("火球术"), move("火球术")])
        ours(6, .enough, foe: side(6, ["坚韧的托雷斯"]), hand: [move("火球术")])

        // A weapon that heals whoever it hits, and somebody who makes everyone miss
        let spear = hit(4, "唤光长枪"), mayor = "诺格弗格市长"
        ours(3, .short(4), foe: side(7), me: side(30, ["唤光长枪"]), attacks: [hit(3), spear])
        ours(6, .unsure, foe: side(6), me: side(30, [mayor]), attacks: [hit(6)])
        ours(6, .unsure, foe: side(6, [mayor]), hand: [move("火球术")])

        // Cards that take our health instead of mana. The log marks them, so this is for an enchantment without the mark.
        for id in ["TIME_615e", "TLC_467e", "CATA_180e", "CATA_155e2"] {
            ours(6, .unsure, foe: side(6), me: side(4, [id]), hand: [move("寒冰箭"), move("闪电箭")])
        }

        // What could end the game for us first
        let two = [move("寒冰箭"), move("闪电箭")]
        ours(6, .unsure, foe: side(6), me: side(3, ["黑市拍卖师"]), hand: two)
        ours(6, .unsure, foe: side(6), me: side(30, ["黑市拍卖师"]), hand: two, deck: 0)
        ours(6, .enough, foe: side(6), me: side(30, ["黑市拍卖师"]), hand: two)
        ours(3, .short(3), foe: side(6), hand: [move("愤怒之锤"), move("愤怒之锤")], strangers: 8)
        ours(6, .enough, foe: side(6), hand: [move("愤怒之锤"), move("愤怒之锤")])
        ours(6, .unsure, foe: side(6), me: side(4, ["血缚小鬼"]), attacks: [hit(3, "血缚小鬼"), hit(3, "血缚小鬼")])
        ours(6, .enough, foe: side(6), me: side(30, ["血缚小鬼"]), attacks: [hit(3, "血缚小鬼"), hit(3, "血缚小鬼")])

        let resting = Lethal(Combat(mine: side(30), theirs: side(30), isOurTurn: false, threat: []), text: text)
        check(resting.ours == nil && resting.theirs != nil, "The opponent's turn")
        check(Lethal(nil, text: text) == Lethal(nil, text: text) && Lethal(nil, text: text).theirs == nil, "Nothing known")
    }

    static func threat() {
        func theirs(_ expected: Int, _ note: Lethal.Note, _ me: Combat.Side, foe: Combat.Side = side(30), by threat: [Combat.Attack], ourTurn: Bool = true, line: UInt = #line) {
            let found = Lethal(Combat(mine: me, theirs: foe, isOurTurn: ourTurn, threat: threat), text: text).theirs
            check(found == Lethal.Line(damage: expected, health: me.health, note: note), "\(String(describing: found))", line: line)
        }
        theirs(0, .none, side(30), by: [])
        theirs(11, .none, side(26), by: [hit(4), hit(7)])
        theirs(22, .enough, side(22), by: [hit(18), hit(4)])
        theirs(22, .taunt, side(22, taunt: true), by: [hit(18), hit(4)])
        theirs(22, .enough, side(22, taunt: true), foe: side(30, ["凯恩·日怒"]), by: [hit(18), hit(4)])
        theirs(22, .secret, side(22, secrets: 1), by: [hit(18), hit(4)])
        theirs(22, .unsure, side(22, immune: true), by: [hit(18), hit(4)])
        theirs(22, .unsure, side(22, ["埃辛诺斯壁垒"]), by: [hit(18), hit(4)])
        theirs(4, .none, side(22, shielded: true), by: [hit(18), hit(4)])
        theirs(4, .unsure, side(4, shielded: true, ["坚韧的托雷斯"]), by: [hit(18), hit(4)])
        theirs(0, .none, side(1), foe: side(30, ["绝望鬼灵"]), by: [hit(3, "绝望鬼灵")])
        theirs(3, .none, side(7), foe: side(30, ["唤光长枪"]), by: [hit(3), hit(4, "唤光长枪")])
        theirs(7, .unsure, side(7), foe: side(30, ["诺格弗格市长"]), by: [hit(7)])
        theirs(7, .unsure, side(7, taunt: true, ["诺格弗格市长"]), by: [hit(7)]) // might hit us all the same
        // Stronger only while it is our turn
        theirs(1, .none, side(3), foe: side(30, ["焦油爬行者"]), by: [hit(3, "焦油爬行者")])
        theirs(3, .enough, side(3), foe: side(30, ["焦油爬行者"]), by: [hit(3, "焦油爬行者")], ourTurn: false)
        print("Made-up numbers passed")
    }

    // MARK: Made-up logs

    /// A game in which we are player 1, up to the numbers that `Engine` finds.
    final class Table {
        let engine = Engine(catalog: LethalCheck.catalog, deck: nil)
        private var next = 100, turns = 0

        init(deck: Int = 0) {
            for side in [1, 2] {
                feed("Player EntityID=\(side + 1) PlayerID=\(side)")
                feed("    tag=HERO_ENTITY value=\(side + 9)")
            }
            for (side, name) in [(1, "Someone#1"), (2, "UNKNOWN HUMAN PLAYER")] {
                engine.consume("GameState.DebugPrintGame() - PlayerID=\(side), PlayerName=\(name)")
            }
            for side in [1, 2] { make(id: side + 9, side, "PLAY", "HERO", ["HEALTH": 30], card: "HERO_0\(side)") }
            for _ in 0..<deck { make(1, "DECK", "SPELL") }
            feed("TAG_CHANGE Entity=GameEntity tag=STATE value=RUNNING")
        }

        func feed(_ body: String) { engine.consume("GameState.DebugPrintPower() - " + body) }
        @discardableResult
        func make(id: Int? = nil, _ side: Int, _ zone: String, _ kind: String, _ numbers: [String: Int] = [:], card: String = "X") -> Int {
            let id = id ?? next
            next = max(next, id) + 1
            feed("FULL_ENTITY - Creating ID=\(id) CardID=\(card)")
            for tag in ["CONTROLLER value=\(side)", "CARDTYPE value=\(kind)", "ZONE value=\(zone)"] + numbers.map({ "\($0) value=\($1)" }) { feed("    tag=" + tag) }
            return id
        }
        func name(_ id: Int) -> String { "[entityName=x id=\(id) zone=x zonePos=0 cardId= player=1]" }
        func tag(_ id: Int, _ name: String, _ value: Any) { feed("TAG_CHANGE Entity=\(self.name(id)) tag=\(name) value=\(value) ") }
        func mine(_ name: String, _ value: Int) { feed("TAG_CHANGE Entity=Someone#1 tag=\(name) value=\(value) ") }

        func turn(_ side: Int) {
            turns += turns == 0 ? side : 1
            feed("TAG_CHANGE Entity=\(side == 1 ? "Someone#1" : "Other#2") tag=CURRENT_PLAYER value=1 ")
            feed("TAG_CHANGE Entity=GameEntity tag=TURN value=\(turns) ")
            for step in ["MAIN_READY", "MAIN_ACTION"] { feed("TAG_CHANGE Entity=GameEntity tag=STEP value=\(step) ") }
        }
        /// The list of what we can do. Those in `aims` can go for the other hero.
        func options(_ legal: [Int], aims: [Int] = [], illegal: [Int] = []) {
            func say(_ text: String) { engine.consume("GameState.DebugPrintOptions() - " + text) }
            say("id=1")
            say("  option 0 type=END_TURN mainEntity= error=INVALID errorParam=")
            for (n, id) in legal.enumerated() {
                say("  option \(n + 1) type=POWER mainEntity=\(name(id)) error=NONE errorParam=")
                say("    target 0 entity=\(name(LethalCheck.theirHero)) error=\(aims.contains(id) ? "NONE" : "REQ_TARGET_TAUNTER") errorParam=")
            }
            for id in illegal { say("  option 9 type=POWER mainEntity=\(name(id)) error=REQ_ENOUGH_MANA errorParam=") }
        }
        /// The same list, with every target spelled out and the reason why the hero isn't one.
        func options(_ entries: [(id: Int, targets: [Int], hero: String)]) {
            func say(_ text: String) { engine.consume("GameState.DebugPrintOptions() - " + text) }
            say("id=2")
            say("  option 0 type=END_TURN mainEntity= error=INVALID errorParam=")
            for (n, entry) in entries.enumerated() {
                say("  option \(n + 1) type=POWER mainEntity=\(name(entry.id)) error=NONE errorParam=")
                for (n, target) in entry.targets.enumerated() { say("    target \(n) entity=\(name(target)) error=NONE errorParam=") }
                say("    target \(entry.targets.count) entity=\(name(LethalCheck.theirHero)) error=\(entry.hero) errorParam=")
            }
        }
        var combat: Combat? { engine.snapshot().combat }
        var ours: Int? { Lethal(combat, text: LethalCheck.text).ours?.damage }
        var theirs: Int? { Lethal(combat, text: LethalCheck.text).theirs?.damage }
    }

    static let myHero = 10, theirHero = 11

    static func board() {
        func one(_ message: String, line: UInt = #line, _ act: (Table) -> Bool) {
            check(act(Table()), message, line: line)
        }
        one("Nothing before the first turn") { $0.combat == nil }
        one("Only listed attackers, and not until the list is there") { t in
            let a = t.make(1, "PLAY", "MINION", ["ATK": 3]), b = t.make(1, "PLAY", "MINION", ["ATK": 4])
            t.turn(1); t.mine("RESOURCES", 5)
            guard t.ours == nil, t.theirs == 0 else { return false }
            t.options([a, b], aims: [a])
            guard t.ours == 3, t.combat?.isSettled == true else { return false }
            t.tag(a, "NUM_ATTACKS_THIS_TURN", 1)
            guard t.ours == 0, t.combat?.isSettled == false else { return false }
            t.turn(2)
            return t.ours == nil
        }
        one("Windfury and weapons") { t in
            let a = t.make(1, "PLAY", "MINION", ["ATK": 3, "WINDFURY": 1]), b = t.make(1, "PLAY", "MINION", ["ATK": 1, "WINDFURY": 3])
            t.make(1, "PLAY", "WEAPON", ["ATK": 2, "HEALTH": 3, "DAMAGE": 2])
            t.tag(myHero, "ATK", 2); t.tag(myHero, "WINDFURY", 1)
            t.turn(1); t.mine("RESOURCES", 1)
            t.options([a, b, myHero], aims: [a, b, myHero])
            return t.ours == 6 + 4 + 2 // one use left
        }
        one("Armor, damage and shields") { t in
            t.tag(theirHero, "DAMAGE", 12); t.tag(theirHero, "ARMOR", 5); t.tag(myHero, "DIVINE_SHIELD", 1)
            t.turn(1)
            return t.combat?.theirs.health == 23 && t.combat?.mine.health == 30 && t.combat?.mine.shielded == true
        }
        one("Locked crystals count as used") { t in
            let bolt = t.make(1, "HAND", "SPELL", ["COST": 2], card: card("寒冰箭").id)
            t.turn(1)
            for (name, value) in [("RESOURCES", 4), ("RESOURCES_USED", 2), ("OVERLOAD_LOCKED", 2), ("TEMP_RESOURCES", 1)] { t.mine(name, value) }
            t.options([bolt], aims: [bolt])
            return t.combat?.mana == 3 && t.ours == 3
        }
        one("Cards that take health, armor or corpses instead of mana") { t in
            let cards = (1...3).map { t.make(1, "HAND", "SPELL", ["COST": 3, "CARD_ALTERNATE_COST": $0], card: card("寒冰箭").id) }
            let bolt = t.make(1, "HAND", "SPELL", ["COST": 3], card: card("闪电箭").id)
            t.tag(myHero, "DAMAGE", 26); t.tag(theirHero, "DAMAGE", 18)
            t.turn(1); t.mine("RESOURCES", 10)
            t.options(cards + [bolt], aims: cards + [bolt])
            guard t.ours == 3 else { return false }
            t.tag(cards[0], "CARD_ALTERNATE_COST", 0)
            t.options(cards + [bolt], aims: cards + [bolt])
            return t.ours == 6
        }
        one("Minions keep that mark on the board, and attack like any other") { t in
            let wing = t.make(1, "PLAY", "MINION", ["ATK": 4, "CARD_ALTERNATE_COST": 3], card: card("重生的翼手龙").id)
            let other = t.make(1, "PLAY", "MINION", ["ATK": 3])
            t.tag(theirHero, "DAMAGE", 23)
            t.turn(1); t.mine("RESOURCES", 1)
            t.options([wing, other], aims: [wing, other])
            return t.ours == 7 && Lethal(t.combat, text: text).ours?.note == .enough
        }
        one("A weapon of theirs with Windfury") { t in
            t.make(2, "PLAY", "WEAPON", ["ATK": 3, "HEALTH": 4, "EXHAUSTED": 1, "WINDFURY": 1], card: "TIME_209t")
            t.tag(myHero, "DAMAGE", 24)
            t.turn(1)
            guard t.theirs == 6 else { return false }
            t.tag(theirHero, "WINDFURY", 1) // the same, should the hero have it as well
            guard t.theirs == 6 else { return false }
            t.make(2, "PLAY", "MINION", ["ATK": 1])
            return t.theirs == 7
        }
        one("A card that can only be traded") { t in
            let blast = t.make(1, "HAND", "SPELL", ["COST": 1], card: card("奉献").id)
            t.turn(1); t.mine("RESOURCES", 5)
            t.options([blast], illegal: [blast])
            guard t.ours == 0 else { return false }
            t.options([blast, blast])
            return t.ours == 2
        }
        one("The hero power, and cards that somebody shuffled into our deck") { t in
            let fire = t.make(1, "PLAY", "HERO_POWER", ["COST": 2], card: "HERO_08bp")
            t.turn(1); t.mine("RESOURCES", 2)
            t.options([fire], aims: [fire])
            guard t.ours == 1, t.combat?.strangers == 0 else { return false }
            t.make(1, "DECK", "SPELL", card: "")
            return t.combat?.strangers == 1 && t.combat?.deckCount == 1
        }
        one("Charge from the hand, unless a taunt is in the way") { t in
            let boar = t.make(1, "HAND", "MINION", ["COST": 1, "ATK": 5, "CHARGE": 1], card: card("突牙").id)
            t.turn(1); t.mine("RESOURCES", 5)
            t.options([boar])
            guard t.ours == 5 else { return false }
            t.make(2, "PLAY", "MINION", ["TAUNT": 1, "HEALTH": 1])
            t.options([boar])
            return t.ours == 0
        }
        one("Their next turn") { t in
            t.make(2, "PLAY", "MINION", ["ATK": 5, "EXHAUSTED": 1])
            t.make(2, "PLAY", "MINION", ["ATK": 2, "WINDFURY": 1])
            t.make(2, "PLAY", "MINION", ["ATK": 7, "FROZEN": 1])
            t.make(2, "PLAY", "MINION", ["ATK": 7, "CANT_ATTACK": 1])
            t.make(2, "PLAY", "LOCATION", ["ATK": 7])
            t.tag(t.make(2, "PLAY", "MINION", ["ATK": 7]), "DORMANT", 1)
            t.make(2, "PLAY", "WEAPON", ["ATK": 3, "HEALTH": 2, "EXHAUSTED": 1]) // put away until then
            t.turn(1)
            return t.theirs == 5 + 4 + 3
        }
        one("Their present turn") { t in
            let old = t.make(2, "PLAY", "MINION", ["ATK": 5])
            t.turn(1); t.turn(2)
            t.make(2, "PLAY", "MINION", ["ATK": 4])
            t.make(2, "PLAY", "MINION", ["ATK": 2, "CHARGE": 1])
            guard t.theirs == 7 else { return false }
            t.feed("FULL_ENTITY - Updating \(t.name(old)) CardID=X") // a rewind lists it again
            for tag in ["CONTROLLER value=2", "CARDTYPE value=MINION", "ZONE value=PLAY", "ATK value=5"] { t.feed("    tag=" + tag) }
            guard t.theirs == 7 else { return false }
            t.tag(old, "EXHAUSTED", 1)
            return t.theirs == 2
        }
        one("Who stands in the way") { t in
            t.turn(1)
            let guardian = t.make(1, "PLAY", "MINION", ["TAUNT": 1])
            guard t.combat?.mine.taunt == true else { return false }
            t.tag(guardian, "STEALTH", 1)
            return t.combat?.mine.taunt == false
        }
        /// Our taunts, with one of theirs that can take it down and one for our hero.
        func siege(_ message: String, _ damage: Int, _ note: Lethal.Note, of health: Int, taunts: [[String: Int]] = [["ATK": 1, "HEALTH": 2]], card: String = "CATA_528t",
                   first: [String: Int] = ["ATK": 3, "HEALTH": 3], line: UInt = #line) {
            one(message, line: line) { t in
                for taunt in taunts { t.make(1, "PLAY", "MINION", taunt.merging(["TAUNT": 1]) { $1 }, card: card.contains("_") ? card : self.card(card).id) }
                t.make(2, "PLAY", "MINION", first, card: "CATA_452t")
                t.make(2, "PLAY", "MINION", ["ATK": 8, "HEALTH": 8], card: "CATA_452t")
                t.tag(myHero, "DAMAGE", 30 - health)
                t.turn(1)
                return Lethal(t.combat, text: text).theirs == Lethal.Line(damage: damage, health: health, note: note)
            }
        }
        one("Heroes are only hurt once a turn") { t in
            for attack in [3, 5] { t.make(2, "PLAY", "MINION", ["ATK": attack, "HEALTH": 3], card: "CATA_452t") }
            t.make(1, "PLAY", "MINION", ["ATK": 1, "HEALTH": 3], card: "GDB_144")
            t.tag(myHero, "DAMAGE", 22)
            t.turn(1)
            return Lethal(t.combat, text: text).theirs == Lethal.Line(damage: 5, health: 8, note: .none)
        }
        siege("One takes down our taunt, the other one kills us", 8, .enough, of: 8)
        siege("What is left isn't enough", 11, .taunt, of: 9)
        siege("Not even close", 11, .none, of: 12)
        siege("Our taunt is too big", 11, .taunt, of: 8, taunts: [["ATK": 1, "HEALTH": 4]])
        siege("Two taunts", 11, .taunt, of: 8, taunts: [["ATK": 1, "HEALTH": 2], ["ATK": 1, "HEALTH": 2]])
        siege("Our taunt has a shield", 11, .taunt, of: 8, taunts: [["ATK": 1, "HEALTH": 2, "DIVINE_SHIELD": 1]])
        siege("Our taunt comes back", 11, .taunt, of: 8, taunts: [["ATK": 1, "HEALTH": 2, "REBORN": 1]])
        siege("Our taunt has a Deathrattle", 11, .taunt, of: 8, taunts: [["ATK": 1, "HEALTH": 2, "DEATHRATTLE": 1]])
        siege("Who knows what our taunt does", 11, .taunt, of: 8, card: "XX_404")
        siege("Our taunt heals us", 11, .taunt, of: 8, taunts: [["ATK": 1, "HEALTH": 2, "LIFESTEAL": 1]])
        siege("Windfury", 11, .enough, of: 11, first: ["ATK": 3, "HEALTH": 3, "WINDFURY": 1])
        siege("Our taunt comes back as strong as it was", 20, .taunt, of: 8, taunts: [["ATK": 4, "HEALTH": 6, "REBORN": 1]], card: "CAP_800", first: ["ATK": 6, "HEALTH": 9, "WINDFURY": 1])
        siege("Windfury, unless it dies on the way", 14, .taunt, of: 11, taunts: [["ATK": 3, "HEALTH": 2]], first: ["ATK": 3, "HEALTH": 3, "WINDFURY": 1])
        siege("Our taunt is stronger in their turn", 14, .taunt, of: 11, card: "焦油爬行者", first: ["ATK": 3, "HEALTH": 3, "WINDFURY": 1])
        one("Silence takes the text away") { t in
            let a = t.make(2, "PLAY", "MINION", ["ATK": 4], card: card("绝望鬼灵").id)
            t.turn(1)
            guard t.theirs == 0 else { return false }
            t.tag(a, "SILENCED", 1)
            return t.theirs == 4
        }
        one("Gone once the game is over") { t in
            t.turn(1)
            t.feed("TAG_CHANGE Entity=Someone#1 tag=PLAYSTATE value=WON ")
            t.feed("TAG_CHANGE Entity=GameEntity tag=STATE value=COMPLETE ")
            return t.combat == nil
        }
        // Records from before have no such field, and it isn't kept.
        let old = try! JSONEncoder().encode(MatchSnapshot())
        check(!String(data: old, encoding: .utf8)!.contains("combat") && (try? JSONDecoder().decode(MatchSnapshot.self, from: old)) != nil, "Old records")
        print("Made-up logs passed")
    }

    // MARK: First the taunts, then the hero

    /// A turn of ours, listed the way the game does.
    final class Fight {
        let t = Table(deck: 5)
        var walls: [Int] = [], others: [Int] = [], entries: [(id: Int, targets: [Int], hero: String)] = []
        private let mana: Int
        private var begun = false

        /// The opponent has `health` left, and we have `mana`.
        init(_ health: Int, mana: Int = 10, mine: Int = 30) {
            if health > 30 { t.tag(LethalCheck.theirHero, "HEALTH", health); t.tag(LethalCheck.theirHero, "ARMOR", 30 - health) }
            self.mana = mana
            t.turn(1); t.turn(2)
            t.tag(LethalCheck.theirHero, "DAMAGE", 30 - health)
            t.tag(LethalCheck.myHero, "DAMAGE", 30 - mine)
        }
        /// Everything so far was there before our turn.
        func begin() {
            if begun { return }
            begun = true
            t.turn(1)
            t.mine("RESOURCES", mana)
        }
        /// A minion of theirs, with Taunt unless told otherwise.
        @discardableResult
        func foe(_ attack: Int, _ health: Int, _ more: [String: Int] = [:], _ name: String = "CATA_528t", blocks: Bool = true) -> Int {
            let id = t.make(2, "PLAY", "MINION", ["ATK": attack, "HEALTH": health, "TAUNT": blocks ? 1 : 0].merging(more) { $1 }, card: id(name))
            if blocks { walls.append(id) } else if more["ELUSIVE"] != 1 { others.append(id) }
            return id
        }
        func id(_ name: String) -> String { name.contains("_") ? name : LethalCheck.card(name).id }
        /// One of ours, there since our last turn.
        @discardableResult
        func fighter(_ attack: Int, _ health: Int, _ more: [String: Int] = [:], _ name: String = "CATA_452t", error: String? = nil) -> Int {
            let one = t.make(1, "PLAY", "MINION", ["ATK": attack, "HEALTH": health].merging(more) { $1 }, card: id(name))
            entries.append((one, walls, error ?? (walls.isEmpty ? "NONE" : "REQ_TARGET_TAUNTER")))
            return one
        }
        /// A card in hand, which may go for any taunt or the hero unless told otherwise.
        @discardableResult
        func hold(_ name: String, _ cost: Int, _ more: [String: Int] = [:], targets: [Int]? = nil, hero: String = "NONE") -> Int {
            let card = LethalCheck.catalog.card(id: id(name))!
            let one = t.make(1, "HAND", card.type, ["COST": cost].merging(more) { $1 }, card: card.id)
            entries.append((one, (targets ?? walls) + others, hero))
            return one
        }
        /// A hand from left to right. Two halves with the same `pair` come from the same card.
        @discardableResult
        func row(_ cards: [(name: String, cost: Int, pair: Int, more: [String: Int])], targets: ((Int) -> [Int]?)? = nil) -> [Int] {
            cards.enumerated().map { i, one in
                var more = one.more
                more["ZONE_POSITION"] = i + 1
                if one.pair > 0 { (more["SHATTERED"], more["CREATOR"], more["TAG_SCRIPT_DATA_NUM_3"]) = (1, 9000 + one.pair, LethalCheck.catalog.card(id: "CATA_489")!.dbfId) }
                return hold(one.name, one.cost, more, targets: targets?(i))
            }
        }
        func power(_ card: String = "HERO_08bp", targets: [Int]? = nil) {
            entries.append((t.make(1, "PLAY", "HERO_POWER", ["COST": 2], card: card), targets ?? walls, "NONE"))
        }
        /// Whatever adds Spell Damage to our next spell only.
        func boost(_ n: Int) {
            begin()
            t.make(1, "PLAY", "ENCHANTMENT", card: "TLC_100t22e")
            t.mine("CURRENT_SPELLPOWER_BASE", n)
        }
        /// Our hero with a weapon.
        func arm(_ attack: Int, uses: Int = 2, _ more: [String: Int] = [:], _ card: String = "CS2_106") {
            t.make(1, "PLAY", "WEAPON", ["ATK": attack, "HEALTH": uses, "DEATHRATTLE": LethalCheck.text(card)?.contains("亡语") == true ? 1 : 0], card: card)
            t.tag(LethalCheck.myHero, "ATK", attack)
            for (name, value) in more { t.tag(LethalCheck.myHero, name, value) }
            entries.append((LethalCheck.myHero, walls, walls.isEmpty ? "NONE" : "REQ_TARGET_TAUNTER"))
        }
        var line: Lethal.Line? {
            begin()
            t.options(entries)
            return Lethal(t.combat, text: LethalCheck.text).ours
        }
    }

    static let blocked = "REQ_TARGET_TAUNTER"

    static func order() {
        func fight(_ message: String, _ expected: Int, _ note: Lethal.Note? = nil, of health: Int, mana: Int = 10, mine: Int = 30, line: UInt = #line, _ set: (Fight) -> Void) {
            let fight = Fight(health, mana: mana, mine: mine)
            set(fight)
            let found = fight.line
            check(found == Lethal.Line(damage: expected, health: health, note: note ?? .short(health - expected)), "\(message): \(String(describing: found))", line: line)
        }
        // 12-27, 12:17:36: 6 mana against 17 health. The spell has a bonus of 2 and hits everyone after its target.
        fight("The turn that the user could have won", 17, .enough, of: 17, mana: 6, mine: 18) { f in
            f.foe(3, 3, [:], "CATA_528t")
            for name in ["EDR_840t1", "EDR_840t"] { f.t.tag(f.foe(3, 3, [:], name, blocks: false), "DORMANT", 1) }
            for name in ["EDR_840t1e1", "EDR_840t1e"] { f.t.make(2, "PLAY", "ENCHANTMENT", card: name) }
            f.hold("CATA_489", 4, ["CURRENT_SPELLPOWER_BASE": 2])
            f.hold("CORE_UNG_205", 1, ["ATK": 2, "HEALTH": 1])
            f.hold("MEND_501", 3, ["ATK": 4, "HEALTH": 2], targets: [], hero: "REQ_MINION_TARGET")
            f.power("HERO_08fbp")
            f.fighter(6, 6, [:], "CATA_452t")
        }
        fight("Every part of a card gets the bonus", 10, of: 30) { f in f.hold("CATA_489", 4, ["CURRENT_SPELLPOWER_BASE": 2]) }
        fight("The taunt survives", 10, of: 30) { f in f.foe(3, 5); f.fighter(6, 6); f.hold("CATA_489", 4, ["CURRENT_SPELLPOWER_BASE": 2]) }

        // Ways to clear one
        fight("Damage to everyone", 8, .enough, of: 8) { f in f.foe(1, 2); f.fighter(6, 6); f.hold("奉献", 4) }
        fight("Damage to everyone that isn't enough", 2, of: 8) { f in f.foe(1, 3); f.fighter(6, 6); f.hold("奉献", 4) }
        fight("The smallest card that does it", 14, of: 30) { f in f.foe(1, 3); f.fighter(8, 8); f.hold("火球术", 4); f.hold("寒冰箭", 2) }
        fight("Two cards for one", 10, of: 30) { f in f.foe(1, 4); f.fighter(10, 8); f.hold("寒冰箭", 2); f.hold("奥术射击", 1) }
        fight("Not worth it", 6, of: 30) { f in f.foe(1, 5); f.fighter(3, 3); f.hold("火球术", 4) }
        fight("The hero power", 5, of: 30, mana: 2) { f in f.foe(1, 1); f.fighter(5, 5); f.power() }
        fight("Another minion", 7, .enough, of: 7) { f in f.foe(2, 2); f.fighter(7, 7); f.fighter(2, 3) }
        fight("The one that gives up least", 9, of: 30) { f in f.foe(2, 3); f.fighter(7, 7); f.fighter(3, 3); f.fighter(2, 3) }
        fight("Two minions for one", 7, of: 30) { f in f.foe(2, 4); f.fighter(7, 7); f.fighter(2, 3); f.fighter(2, 3) }
        fight("The hero", 7, of: 30) { f in f.foe(2, 2); f.fighter(7, 7); f.arm(2) }
        fight("Cards that can't hit a hero", 7, .enough, of: 7) { f in f.foe(5, 3); f.fighter(7, 7); f.hold("CORE_CS2_076", 2, hero: "REQ_MINION_TARGET") }

        // A card or an attack counts once.
        fight("On the taunt or on the hero", 6, of: 30) { f in f.foe(1, 6); f.fighter(5, 5); f.hold("火球术", 4) }
        fight("One attack each", 3, of: 30) { f in f.foe(1, 3); f.fighter(3, 3); f.fighter(3, 3) }
        fight("Mana for one of them", 6, of: 30, mana: 5) { f in f.foe(1, 3); f.fighter(6, 6); f.hold("寒冰箭", 3); f.hold("闪电箭", 3) }

        // Windfury
        fight("Whoever survives hits again", 4, of: 30) { f in f.foe(2, 4); f.fighter(4, 3, ["WINDFURY": 1]) }
        fight("Whoever dies doesn't", 0, of: 30) { f in f.foe(3, 4); f.fighter(4, 3, ["WINDFURY": 1]) }
        fight("Nor does a frozen one", 0, of: 30) { f in f.foe(1, 4, [:], "水元素"); f.fighter(4, 9, ["WINDFURY": 1]) }
        fight("Nor does one whose attack sets something off", 0, of: 30) { f in f.foe(1, 4); f.fighter(4, 9, ["WINDFURY": 1], "雷加尔·大地之怒") }
        fight("Poison kills any of them", 7, of: 30) { f in f.foe(1, 9); f.fighter(7, 7); f.fighter(1, 1, ["POISONOUS": 1]) }
        fight("Nor a poisoned one", 0, of: 30) { f in f.foe(1, 4, ["POISONOUS": 1]); f.fighter(4, 9, ["WINDFURY": 1]) }

        // Several taunts
        fight("Two at once", 8, .enough, of: 8) { f in f.foe(1, 2); f.foe(1, 1); f.fighter(6, 6); f.hold("奉献", 4) }
        fight("One of two isn't enough", 2, of: 8) { f in f.foe(1, 2); f.foe(1, 3); f.fighter(6, 6); f.hold("奉献", 4) }
        fight("One each", 6, of: 30) { f in f.foe(1, 2); f.foe(1, 3); f.fighter(6, 6); f.fighter(2, 2); f.fighter(3, 3) }
        fight("Twice, if the first one doesn't kill it", 2, of: 30) { f in f.foe(4, 5); f.foe(0, 6); f.fighter(6, 1, ["WINDFURY": 1]); f.fighter(2, 3) }
        fight("Not the same one for both", 0, of: 30) { f in f.foe(1, 2); f.foe(1, 2); f.fighter(6, 6); f.fighter(2, 2) }

        // Divine Shield
        fight("A shield takes the damage", 2, of: 8) { f in f.foe(1, 2, ["DIVINE_SHIELD": 1]); f.fighter(6, 6); f.hold("奉献", 4) }
        fight("The hero power first", 8, of: 30) { f in f.foe(1, 2, ["DIVINE_SHIELD": 1]); f.fighter(6, 6); f.power(); f.hold("奉献", 4) }
        fight("A shield that takes three", 2, .short(6), of: 8) { f in
            f.foe(1, 1, ["DIVINE_SHIELD": 1], "坚韧的托雷斯"); f.fighter(6, 6); f.fighter(1, 1); f.hold("奉献", 4)
        }

        fight("One card can't take the shield and hit twice", 6, of: 30) { f in f.foe(0, 4, ["DIVINE_SHIELD": 1]); f.fighter(3, 3); f.hold("CATA_489", 4) }
        fight("Whoever breaks the shield takes its Spell Damage along", 4, of: 30, mana: 3) { f in
            f.foe(1, 4, ["DIVINE_SHIELD": 1]); f.fighter(5, 1); f.fighter(1, 1, ["SPELLPOWER": 1]); f.hold("寒冰箭", 3)
            f.begin(); f.t.mine("CURRENT_SPELLPOWER_BASE", 1)
        }
        // Reborn: it comes back with 1 health, and stands in the way again.
        fight("Comes back", 2, of: 8) { f in f.foe(1, 2, ["REBORN": 1]); f.fighter(6, 6); f.hold("奉献", 4) }
        fight("Comes back, and dies again", 9, of: 30) { f in f.foe(1, 2, ["REBORN": 1]); f.fighter(7, 7); f.fighter(1, 1); f.hold("奉献", 4) }

        fight("Nor hit everyone first, and the second life later", 6, of: 30) { f in f.foe(9, 3, ["REBORN": 1]); f.foe(1, 2); f.fighter(6, 6); f.hold("CATA_489", 4) }
        // Those that nobody can hit now
        fight("Immune", 6, of: 30) { f in f.foe(1, 1, ["IMMUNE": 1, "TAUNT": 1], blocks: false); f.fighter(6, 6) }
        fight("Hidden ones don't block, but could begin to", 6, .unsure, of: 6) { f in
            f.foe(1, 1); f.foe(1, 5, ["STEALTH": 1, "TAUNT": 1], blocks: false); f.fighter(6, 6); f.fighter(1, 1)
        }
        fight("Dormant", 6, .enough, of: 6) { f in f.foe(1, 1); f.t.tag(f.foe(1, 5, ["TAUNT": 1], blocks: false), "DORMANT", 1); f.fighter(6, 6); f.fighter(1, 1) }
        fight("Elusive: not with cards", 3, of: 30) { f in f.foe(1, 3); f.fighter(6, 6); f.hold("寒冰箭", 2, targets: [LethalCheck.myHero]) }
        fight("Elusive: with attacks", 9, of: 30) { f in f.foe(1, 3); f.fighter(6, 6); f.fighter(3, 3); f.hold("寒冰箭", 2, targets: [LethalCheck.myHero]) }
        fight("More in the way than we know of", 0, of: 30) { f in
            let other = f.foe(1, 1, blocks: false)
            f.foe(1, 1); f.walls.append(other)
            f.fighter(6, 6); f.fighter(1, 1)
        }

        // Rush: not at the hero in its first turn
        fight("Rush clears the way", 6, of: 30) { f in f.foe(1, 3); f.fighter(6, 6); f.fighter(4, 4, ["RUSH": 1], error: "REQ_MINION_TARGET") }
        fight("Rush never hits the hero", 1, of: 30) { f in f.foe(1, 1); f.fighter(6, 6, ["RUSH": 1], error: "REQ_MINION_TARGET"); f.fighter(1, 1) }
        fight("Nor when the hero is only said to be behind a taunt", 1, of: 30) { f in
            f.foe(1, 1); f.fighter(1, 1)
            f.begin()
            let new = f.t.make(1, "HAND", "MINION", ["ATK": 6, "HEALTH": 6, "RUSH": 1], card: "CATA_452t")
            f.t.tag(new, "ZONE", "PLAY")
            f.entries.append((new, f.walls, LethalCheck.blocked))
        }
        fight("Rush from the hand", 6, of: 30) { f in f.foe(1, 1); f.fighter(6, 6); f.hold("CS2_171", 1, ["ATK": 1, "HEALTH": 1, "RUSH": 1], hero: "REQ_MINION_TARGET") }
        fight("Charge once the way is clear", 7, of: 30) { f in f.foe(1, 2); f.hold("奉献", 4); f.hold("突牙", 3, ["ATK": 5, "HEALTH": 1, "CHARGE": 1], hero: "REQ_MINION_TARGET") }
        fight("Charge at the taunt", 6, of: 30) { f in f.foe(1, 1); f.fighter(6, 6); f.hold("CS2_171", 1, ["ATK": 1, "HEALTH": 1, "CHARGE": 1], hero: "REQ_MINION_TARGET") }

        // What else a taunt can do
        fight("Lifesteal heals them when it is attacked", 5, of: 30) { f in f.foe(2, 1, ["LIFESTEAL": 1]); f.fighter(7, 7); f.fighter(1, 1) }
        fight("But not when it is hit by a card", 9, of: 30) { f in f.foe(2, 2, ["LIFESTEAL": 1]); f.fighter(7, 7); f.hold("奉献", 4) }
        fight("Our hero can't take the damage", 2, of: 30, mine: 5) { f in f.foe(5, 2); f.fighter(7, 7); f.arm(2) }
        fight("A Deathrattle", 8, .unsure, of: 8) { f in f.foe(1, 2, [:], "下水道小鬼"); f.fighter(6, 6); f.hold("奉献", 4) }
        fight("A Deathrattle that somebody gave it", 8, .unsure, of: 8) { f in f.foe(1, 2, ["DEATHRATTLE": 1]); f.fighter(6, 6); f.hold("奉献", 4) }
        fight("A number to rely on", 2, of: 9) { f in f.foe(1, 2, [:], "下水道小鬼"); f.fighter(6, 6); f.hold("奉献", 4) }
        fight("A Deathrattle next to it", 8, .unsure, of: 8) { f in f.foe(1, 2); f.foe(1, 1, [:], "下水道小鬼", blocks: false); f.fighter(6, 6); f.hold("奉献", 4) }
        fight("A Deathrattle that only gives cards", 8, .enough, of: 8) { f in f.foe(1, 2, ["DEATHRATTLE": 1], "崩坏的卡洛夫"); f.fighter(6, 6); f.hold("奉献", 4) }
        fight("One next to it that isn't hit", 6, .enough, of: 6) { f in f.foe(1, 3); f.foe(1, 1, [:], "下水道小鬼", blocks: false); f.fighter(6, 6); f.hold("寒冰箭", 3) }
        fight("The safe way, if there is one", 6, .enough, of: 6) { f in
            f.foe(1, 2); f.foe(1, 1, [:], "下水道小鬼", blocks: false); f.fighter(6, 6); f.hold("寒冰箭", 2); f.hold("奉献", 4)
        }
        fight("Turns damage into something else", 9, .unsure, of: 9) { f in f.foe(1, 2, [:], "时流亡魂"); f.fighter(7, 7); f.hold("奉献", 4) }
        fight("Hurts us when it is attacked", 6, .unsure, of: 6) { f in f.foe(1, 1, [:], "怒刺蛮兵"); f.fighter(6, 1); f.fighter(1, 1) }
        fight("The rest, picked at random, when there is nobody else", 13, of: 30) { f in f.foe(1, 2); f.fighter(10, 9); f.hold("TIME_855", 3) }
        fight("Or when there are too many", 8, of: 30) { f in f.foe(1, 2); for _ in 0..<2 { f.foe(1, 2, blocks: false) }; f.fighter(8, 9); f.hold("TIME_855", 3) }
        fight("Aimed at the taunt, the hero is among the others", 12, of: 30) { f in f.foe(1, 3); f.fighter(10, 9); f.hold("TIME_855", 3) }
        fight("A card that isn't known", 8, .unsure, of: 8) { f in f.foe(1, 2, [:], "XX_404"); f.fighter(6, 6); f.hold("奉献", 4) }
        fight("Secrets", 8, .secret, of: 8) { f in
            f.foe(1, 2); f.fighter(6, 6); f.hold("奉献", 4)
            f.t.feed("FULL_ENTITY - Creating ID=900 CardID=")
            for tag in ["CONTROLLER value=2", "SECRET value=1", "ZONE value=SECRET"] { f.t.feed("    tag=" + tag) }
        }

        // What else ours can do
        fight("One that dies for others takes its bonus along", 2, of: 30) { f in f.foe(3, 2); f.fighter(6, 6); f.fighter(2, 2, [:], "恐狼前锋") }
        fight("One with a Deathrattle can't be spent", 2, of: 30) { f in f.foe(3, 2); f.fighter(6, 6); f.fighter(2, 2, ["DEATHRATTLE": 1]) }
        fight("But it may survive", 6, of: 30) { f in f.foe(1, 2); f.fighter(6, 6); f.fighter(2, 2, ["DEATHRATTLE": 1]) }
        fight("Hurts ours after each spell", 8, .unsure, of: 8) { f in f.foe(1, 2); f.fighter(6, 6, [:], "狂野炎术师"); f.hold("奉献", 4) }
        fight("Cards that spoil others can't go first", 3, of: 30) { f in f.foe(1, 3); f.fighter(6, 6); f.hold("灼烧之风", 3) }
        fight("Drawing could kill us first", 3, of: 30, mine: 4) { f in f.foe(1, 3); f.fighter(6, 6); f.hold("愤怒之锤", 3) }
        fight("Their hero is immune", 0, of: 30) { f in f.t.tag(LethalCheck.theirHero, "IMMUNE", 1); f.foe(1, 2); f.fighter(6, 6); f.hold("奉献", 4) }
        // What the second review found, and whatever is like it.
        fight("It comes back as strong as it was", 0, of: 8) { f in f.foe(4, 6, ["REBORN": 1], "CAP_800"); f.fighter(6, 6); f.fighter(1, 1); f.fighter(8, 8) }
        fight("So does whoever got that from another card", 0, of: 8) { f in
            f.foe(4, 4, ["REBORN": 1]); f.t.make(2, "PLAY", "ENCHANTMENT", card: "EDR_100t9e"); f.fighter(4, 4); f.fighter(1, 1); f.fighter(8, 8)
        }
        fight("Even if that is only said in English", 0, of: 8) { f in f.foe(4, 4, ["REBORN": 1]); f.t.make(2, "PLAY", "ENCHANTMENT", card: "CAP_800e"); f.fighter(4, 4); f.fighter(1, 1); f.fighter(8, 8) }
        fight("What hits the hero as well still counts", 2, of: 8) { f in f.foe(1, 1, ["REBORN": 1], "CAP_800"); f.fighter(8, 8); f.hold("奉献", 3) }
        for name in ["CORE_ULD_280", "CATA_185", "RLK_831", "CORE_FP1_022"] {
            fight("Its Deathrattle isn't harmless: \(name)", 8, .unsure, of: 8) { f in f.foe(1, 2, ["DEATHRATTLE": 1], name); f.fighter(6, 6); f.hold("奉献", 3) }
        }
        fight("Nobody knows which one it has got", 8, .unsure, of: 8) { f in f.foe(1, 2, ["DEATHRATTLE": 1], "BE_731"); f.fighter(6, 6); f.hold("奉献", 3) }
        fight("After a Battlecry that ends in another way", 8, .unsure, of: 8) { f in f.foe(1, 2, ["DEATHRATTLE": 1], "END_018"); f.fighter(6, 6); f.hold("奉献", 3) }
        fight("But this one is harmless", 8, .enough, of: 8) { f in f.foe(1, 2, ["DEATHRATTLE": 1], "TIME_209"); f.fighter(6, 6); f.hold("奉献", 3) }
        fight("So does one next to it", 8, .unsure, of: 8) { f in f.foe(1, 2); f.foe(4, 2, ["DEATHRATTLE": 1], "CORE_ULD_280", blocks: false); f.fighter(6, 6); f.hold("奉献", 3) }
        fight("Unless it isn't touched", 6, .enough, of: 6) { f in f.foe(1, 2); f.foe(4, 2, ["DEATHRATTLE": 1], "CORE_ULD_280", blocks: false); f.fighter(6, 6); f.fighter(2, 2) }
        fight("Cards for their owner are harmless", 8, .enough, of: 8) { f in f.foe(1, 2, ["DEATHRATTLE": 1], "CORE_DRG_107"); f.fighter(6, 6); f.hold("奉献", 3) }

        fight("The spell that breaks the shield uses up the bonus", 8, of: 9) { f in
            f.foe(1, 5, ["DIVINE_SHIELD": 1]); f.fighter(9, 9); f.hold("寒冰箭", 2); f.hold("寒冰箭", 2); f.boost(2)
        }
        fight("So does one that hits everyone", 7, of: 9) { f in f.foe(1, 5, ["DIVINE_SHIELD": 1]); f.fighter(9, 9); f.hold("奉献", 3); f.hold("寒冰箭", 2); f.boost(2) }
        fight("Nor can another one come before that", 7, of: 13) { f in f.foe(1, 4, ["DIVINE_SHIELD": 1]); f.fighter(9, 9); f.hold("奉献", 3); f.hold("寒冰箭", 2); f.boost(2) }
        fight("When the bonus is for the hero, it can", 14, .enough, of: 14) { f in
            f.foe(1, 2, ["DIVINE_SHIELD": 1]); f.fighter(7, 7); f.hold("寒冰箭", 2); f.hold("奉献", 3); f.hold("闪电箭", 1); f.boost(2)
        }
        fight("The hero power doesn't", 9, .enough, of: 9) { f in f.foe(1, 5, ["DIVINE_SHIELD": 1]); f.fighter(9, 9); f.hold("寒冰箭", 2); f.power(); f.boost(2) }
        fight("The bonus breaks the shield, another one does the rest", 9, .enough, of: 9) { f in
            f.foe(1, 3, ["DIVINE_SHIELD": 1]); f.fighter(9, 9); f.hold("寒冰箭", 2); f.hold("寒冰箭", 2); f.boost(2)
        }
        fight("Turns into a minion once the shield is broken", 7, of: 8) { f in
            f.foe(1, 4, ["DIVINE_SHIELD": 1]); f.fighter(8, 8); f.hold("闪电箭", 1); f.hold("熔炼黄金", 3, ["TAG_SCRIPT_DATA_NUM_1": 1])
        }
        fight("By a spell that hits everyone", 4, of: 8) { f in
            f.foe(1, 4, ["DIVINE_SHIELD": 1]); f.fighter(8, 8); f.hold("闪电风暴", 3); f.hold("熔炼黄金", 3, ["TAG_SCRIPT_DATA_NUM_1": 1])
        }
        fight("One more spell is fine", 8, .enough, of: 8) { f in
            f.foe(1, 4, ["DIVINE_SHIELD": 1]); f.fighter(8, 8); f.hold("闪电箭", 1); f.hold("熔炼黄金", 3, ["TAG_SCRIPT_DATA_NUM_1": 2])
        }
        fight("It breaks the shield itself", 8, .enough, of: 8) { f in
            f.foe(1, 3, ["DIVINE_SHIELD": 1]); f.fighter(8, 8); f.hold("闪电箭", 1); f.hold("熔炼黄金", 3, ["TAG_SCRIPT_DATA_NUM_1": 1])
        }
        fight("Only one of them can be the first", 12, of: 14) { f in f.hold("奥术涌流", 4); f.hold("熔炼黄金", 3, ["TAG_SCRIPT_DATA_NUM_1": 1]); f.boost(2) }

        func crowd(_ f: Fight, _ n: Int, _ name: String = "CATA_452t") { for _ in 0..<n { f.t.make(1, "PLAY", "MINION", ["ATK": 0, "HEALTH": 3], card: name) } }
        let doom = ["ATK": 5, "HEALTH": 7, "CHARGE": 1]
        fight("Those it summons take the last places", 5, of: 8) { f in crowd(f, 5); f.hold("恶魔来袭", 4); f.hold("末日守卫", 5, doom) }
        fight("With enough of them it works", 8, .enough, of: 8) { f in crowd(f, 4); f.hold("恶魔来袭", 4); f.hold("末日守卫", 5, doom) }
        fight("Each spell brings another one", 5, of: 8) { f in crowd(f, 5); crowd(f, 1, "CORE_NEW1_026"); f.hold("寒冰箭", 2); f.hold("末日守卫", 5, doom) }
        fight("The card itself brings another one", 5, of: 8) { f in
            crowd(f, 6); f.t.make(1, "PLAY", "ENCHANTMENT", card: "CAP_802e1"); f.hold("寒冰箭", 2); f.hold("末日守卫", 5, doom)
        }
        fight("Using one card discards the other", 3, of: 6) { f in f.fighter(0, 2, [:], "BE_EVENT_103"); f.hold("恶魔来袭", 4); f.hold("恶魔来袭", 4) }
        fight("Even when whoever brought them is gone", 3, of: 6) { f in f.t.make(1, "PLAY", "ENCHANTMENT", card: "BE_EVENT_103e"); f.hold("恶魔来袭", 4); f.hold("恶魔来袭", 4) }
        fight("Using one card turns the other into something else", 6, of: 10) { f in
            f.foe(1, 4, ["DIVINE_SHIELD": 1]); f.fighter(10, 9); f.hold("火球术", 2); f.hold("寒冰箭", 2); f.t.make(1, "PLAY", "ENCHANTMENT", card: "JAIL_319e")
        }
        fight("Attacking costs us a card", 3, of: 9) { f in
            f.foe(1, 3, ["DIVINE_SHIELD": 1]); f.fighter(6, 6); f.fighter(1, 5, [:], "CORE_ICC_218"); f.hold("寒冰箭", 2)
        }
        fight("So does this weapon", 3, of: 9) { f in f.foe(1, 3, ["DIVINE_SHIELD": 1]); f.fighter(6, 6); f.arm(1, uses: 2, [:], "END_016"); f.hold("寒冰箭", 2) }
        fight("This one takes a minion back when it breaks", 3, of: 6) { f in f.foe(1, 3); f.fighter(6, 6); f.arm(3, uses: 1, [:], "CORE_DAL_720") }
        fight("Without its friend, this one is weaker", 2, of: 3) { f in f.foe(3, 2); f.fighter(2, 2); f.fighter(3, 4, [:], "CORE_GVG_013") }
        fight("And this weapon, without Spell Damage", 2, of: 3) { f in f.foe(3, 2); f.fighter(2, 2, ["SPELLPOWER": 1]); f.arm(3, uses: 3, [:], "CORE_KAR_063") }
        fight("And a pirate, without a weapon", 1, of: 3) { f in f.foe(1, 1); f.fighter(3, 3, [:], "CORE_WON_351"); f.arm(1, uses: 1) }
        fight("Without this one, the spell costs more", 3, of: 5, mana: 1) { f in
            f.foe(1, 3, ["DIVINE_SHIELD": 1]); f.fighter(2, 1, [:], "CORE_UNG_034"); f.fighter(5, 1); f.hold("寒冰箭", 1)
        }
        fight("Changes the health of whoever attacks", 5, .unsure, of: 5) { f in f.foe(3, 2); f.fighter(2, 9, ["WINDFURY": 1]); f.fighter(3, 1, [:], "TLC_811") }
        fight("Whoever was hurt turns into another", 0, of: 6) { f in f.foe(1, 3); f.fighter(3, 9, ["WINDFURY": 1], "TIME_055") }
        fight("Returns to the hand after such a card", 6, .unsure, of: 6) { f in f.foe(1, 3); f.fighter(6, 5, ["CHARGE": 1], "CORE_CS3_019"); f.hold("眼棱", 3, hero: "REQ_MINION_TARGET") }
        for mine in [true, false] {
            fight("Heroes are only hurt once a turn", 5, of: 10) { f in
                if mine { f.fighter(0, 3, [:], "GDB_144") } else { f.foe(3, 3, [:], "GDB_144", blocks: false) }
                f.fighter(5, 5); f.fighter(5, 5)
            }
        }
        fight("Once would be enough", 5, .unsure, of: 5) { f in f.foe(3, 3, [:], "GDB_144", blocks: false); f.fighter(5, 5); f.fighter(5, 5) }
        fight("Not with a taunt either", 2, of: 10) { f in f.foe(3, 3, [:], "GDB_144", blocks: false); f.foe(1, 2); f.fighter(5, 5); f.fighter(5, 5); f.hold("奉献", 3) }
        print("First the taunts passed")
    }

    /// A card that was split when it was drawn, and what it does once both halves lie next to each other again.
    static func halves() {
        typealias Card = (name: String, cost: Int, pair: Int, more: [String: Int])
        let left = "CATA_489t", right = "CATA_489t2" // 4 to one of them, 2 to everyone
        func half(_ name: String, _ pair: Int = 1, cost: Int = 4, bonus: Int = 0) -> Card { (name, cost, pair, bonus > 0 ? ["CURRENT_SPELLPOWER_BASE": bonus] : [:]) }
        func other(_ name: String, _ cost: Int, _ more: [String: Int] = [:]) -> Card { (name, cost, 0, more) }
        func reach(_ message: String, _ expected: Int, mana: Int, of health: Int = 30, _ cards: [Card], line: UInt = #line, _ more: (Fight) -> Void = { _ in }) {
            let fight = Fight(health, mana: mana)
            more(fight)
            fight.row(cards)
            let found = fight.line
            check(found == Lethal.Line(damage: expected, health: health, note: expected >= health ? .enough : .short(health - expected)), "\(message): \(String(describing: found))", line: line)
        }
        let ice = other("寒冰箭", 2), shard: Card = ("CORE_UNG_205", 1, 0, ["ATK": 2, "HEALTH": 1])
        reach("The Ice Bolt, then both parts for the price of one", 9, mana: 6, [half(left), ice, half(right)])
        reach("Too little mana for that", 4, mana: 5, [half(left), ice, half(right)])
        reach("Enough for all three without it", 9, mana: 10, [half(left), ice, half(right)])
        reach("Each half brings its own bonus", 13, mana: 6, [half(left, bonus: 1), ice, half(right, bonus: 1)])
        reach("As much as the dearer half", 9, mana: 6, [half(left, cost: 2), ice, half(right)])
        reach("A minion that only has to get out of the way", 6, mana: 5, [half(left), shard, half(right)])
        reach("Nothing gets out of the way without a reason", 4, mana: 4, [half(left), shard, half(right)])
        reach("A card that draws one", 6, mana: 6, [half(left), other("MEND_504", 2), half(right)])
        reach("Cards that lie further outside don't matter", 12, mana: 8, [ice, half(left), ice, half(right)])
        reach("Halves of two different cards", 7, mana: 6, [half(left, 1), ice, half(right, 2)])
        reach("The same half twice", 7, mana: 6, [half(left), ice, half(left)])
        reach("One pair inside the other", 15, mana: 10, [half(left, 1), half(left, 2), ice, half(right, 2), half(right, 1)])
        reach("Mana for the inner one only", 9, mana: 9, [half(left, 1), half(left, 2), ice, half(right, 2), half(right, 1)])
        for name in ["XX_404", "CORE_CS2_024"] { // unknown, and locked
            let fight = Fight(30, mana: 6)
            fight.row([half(left)])
            fight.t.make(1, "HAND", "SPELL", ["COST": 0, "ZONE_POSITION": 2], card: name)
            fight.t.tag(fight.hold(right, 4, ["SHATTERED": 1, "CREATOR": 9001, "TAG_SCRIPT_DATA_NUM_3": catalog.card(id: "CATA_489")!.dbfId]), "ZONE_POSITION", 3)
            check(fight.line == Lethal.Line(damage: 4, health: 30, note: .short(26)), "It stays between them: \(String(describing: fight.line))")
        }
        // With somebody in the way
        reach("The bolt and the part for everyone clear the taunt", 12, mana: 6, of: 12, [half(left), ice, half(right)]) { f in f.foe(1, 5); f.fighter(6, 6) }
        reach("The taunt is too big for both, so everything goes past it", 9, mana: 6, [half(left), ice, half(right)]) { f in f.foe(1, 10); f.fighter(6, 6) }
        // The first spell uses up a bonus like that, and the whole card can't be the first.
        reach("The bonus goes to the bolt", 11, mana: 6, [half(left), ice, half(right)]) { f in f.boost(2) }
        reach("Only a minion comes before it", 10, mana: 5, [half(left), shard, half(right)]) { f in f.boost(2) }
        // Every card in between has to be playable for sure. What this says has to be possible, so less is fine.
        func most(_ message: String, _ possible: Int, mana: Int, _ cards: [(String, Int)], costs: (Int, Int) = (4, 4), foes: [(attack: Int, health: Int, more: [String: Int], blocks: Bool)] = [],
                  mates: Int = 0, power: Int = 0, exactly: Bool = false, line: UInt = #line, _ more: (Fight) -> Void = { _ in }) {
            let fight = Fight(200, mana: mana)
            for one in foes { fight.foe(one.attack, one.health, one.more, blocks: one.blocks) }
            for _ in 0..<mates { fight.fighter(0, 3, ["SPELLPOWER": power]); fight.entries.removeLast() }
            if power > 0 { fight.begin(); fight.t.mine("CURRENT_SPELLPOWER_BASE", mates*power) }
            more(fight)
            var hand: [Card] = cards.map { name, cost in
                name == left ? half(left, cost: costs.0) : name == right ? half(right, cost: costs.1) : other(name, cost, name == "CORE_UNG_205" ? ["ATK": 2, "HEALTH": 1] : [:])
            }
            for i in hand.indices { hand[i].more["ZONE_POSITION"] = i + 1 }
            for one in hand {
                var more = one.more
                if one.pair > 0 { (more["SHATTERED"], more["CREATOR"], more["TAG_SCRIPT_DATA_NUM_3"]) = (1, 9001, catalog.card(id: "CATA_489")!.dbfId) }
                let words = LethalCheck.text(one.name)!
                fight.hold(one.name, one.cost, more, hero: words.contains("随从造成") ? "REQ_MINION_TARGET" : "NONE")
            }
            let found = fight.line!.damage
            check(exactly ? found == possible : found <= possible, "\(message): \(found), but no more than \(possible) is possible", line: line)
        }
        let first = ("CORE_SW_108", 1), smite = ("CORE_CS1_130", 1), sparks = ("CORE_BOT_451", 1), piece = ("CORE_UNG_205", 1), (l, r) = ((left, 4), (right, 4))
        most("The first one kills the only target of the second", 4, mana: 6, [l, first, first, r], foes: [(1, 2, [:], false)])
        most("Three damage as well", 4, mana: 6, [l, smite, smite, r], foes: [(1, 3, [:], false)])
        most("The other minion can't be chosen", 4, mana: 6, [l, first, first, r], foes: [(1, 1, [:], false), (1, 1, ["ELUSIVE": 1], false)])
        most("A taunt", 10, mana: 6, [l, first, first, r], foes: [(1, 2, [:], true)]) { f in f.fighter(6, 6) }
        most("The bonus is for another card, which leaves nobody", 13, mana: 9, [("CATA_489", 4), l, first, r], foes: [(1, 1, [:], false)]) { f in f.boost(1) }
        most("One place, for a minion and a spell that summons", 4, mana: 6, [l, piece, sparks, r], mates: 6)
        most("One place, for two spells that summon", 4, mana: 6, [l, sparks, sparks, r], mates: 6)
        most("By then the halves are one card, which costs more", 8, mana: 6, [("CS2_171", 1), l, ("CORE_CS2_093", 3), r], costs: (3, 4), foes: [(0, 4, [:], true)]) { f in f.boost(2) }
        most("Only our own minion can be chosen, and its Spell Damage goes with it", 6, mana: 6, [l, first, r], foes: [(2, 4, ["ELUSIVE": 1], false)], mates: 1, power: 1)
        most("One of theirs can", 8, mana: 6, [l, first, r], foes: [(2, 4, [:], false)], mates: 1, power: 1, exactly: true)
        // The inner one gets the bonus, and by then the outer halves are one card, which costs more.
        for (one, two) in [(4, 3), (3, 4)] {
            let fight = Fight(200, mana: 8)
            fight.row([half(left, 2, cost: one), half(left, 1), shard, half(right, 1), half(right, 2, cost: two)])
            fight.boost(2)
            check(fight.line!.damage <= (one == 4 ? 10 : 12), "Inside of another pair: \(fight.line!.damage)")
        }
        most("Freezing may always be used on their hero", 6, mana: 6, [l, ("JAIL_125", 1), ("END_020", 1), r], foes: [(1, 1, [:], false)], exactly: true)
        most("A single one of those can go first", 6, mana: 5, [l, first, r], foes: [(1, 5, [:], false)], exactly: true)
        most("So it can with two others, if they don't need anybody", 8, mana: 8, [l, first, ("CORE_CS2_093", 3), r], foes: [(1, 5, [:], false)], exactly: true)
        most("A minion and a spell that summons, with a place for each", 6, mana: 7, [l, piece, sparks, r], mates: 4, exactly: true)
        print("Cards in two halves passed")
    }

    // MARK: Boards played out in every possible way

    /// Knows nothing about `Lethal`: it plays every card and every attack in every order, and says how much the hero can lose.
    struct Play: Hashable {
        struct Foe: Hashable { var attack: Int, health: Int; var shield = false, reborn = false, heals = false, taunt = true, elusive = false }
        struct Fighter: Hashable { var attack: Int, health: Int; var uses = 1, hero = true, power = 0, deadly = false }
        /// `few` hits two others at random. After `counter` more spells, the card can't be cast anymore.
        /// Two halves with the same `pair` become one card as soon as nothing is between them. `own` is a bonus of this card.
        struct Hand: Hashable { var cost = 0, isSpell = true, aim = 0, hero = true, destroys = false, face = 0, wide = 0, pack = 0, few = 0, counter = 0, pair = 0, own = 0, summons = 0, isMinion = false, fighter: Fighter? }
        var foes: [Foe] = [], fighters: [Fighter] = [], hand: [Hand] = []
        var mana: Int
        var idle = 0 // minions of ours that only take a place
        var boost = 0 // for the next spell
        var shield = false // of their hero
        var dealt = 0

        private static func hurt(_ foe: inout Foe, _ n: Int, isDeadly: Bool = false) {
            if n > 0 { if foe.shield { foe.shield = false } else { foe.health -= isDeadly ? 1000 : n } }
        }
        private mutating func hurtHero(_ n: Int) {
            if n > 0 { if shield { shield = false } else { dealt += n } }
        }
        private mutating func bury() {
            foes = foes.compactMap { foe in
                if foe.health > 0 { return foe }
                var back = foe
                (back.health, back.shield, back.reborn) = (1, false, false)
                return foe.reborn ? back : nil
            }
            fighters.removeAll { $0.health <= 0 }
        }
        private mutating func join() {
            while let i = hand.indices.dropLast().first(where: { hand[$0].pair > 0 && hand[$0].pair == hand[$0+1].pair }) {
                let other = hand.remove(at: i+1)
                hand[i] = Hand(cost: max(hand[i].cost, other.cost), aim: hand[i].aim+other.aim, wide: hand[i].wide+other.wide, own: hand[i].own+other.own)
            }
        }
        /// With bad luck, as far as there is any.
        func most(_ seen: inout [Play: Int]) -> Int {
            if let known = seen[self] { return known }
            var best = dealt
            let room = 7 - idle - fighters.filter { $0.health < 50 }.count // the hero doesn't take one
            for (i, card) in hand.enumerated() where card.cost <= mana && (i == 0 || hand[i - 1] != card) && (room > 0 || !card.isMinion && card.summons == 0 && card.fighter == nil) {
                for target in -1..<foes.count {
                    var next = self
                    next.hand.remove(at: i)
                    next.join()
                    next.mana -= card.cost
                    var bonus = 0
                    if card.isSpell {
                        bonus = fighters.reduce(boost + card.own) { $0 + $1.power }
                        next.boost = 0
                        next.hand = next.hand.compactMap { other in
                            var other = other
                            if other.counter == 1 { return nil }
                            other.counter = max(0, other.counter - 1)
                            return other
                        }
                    }
                    if target < 0 {
                        if card.destroys || card.aim > 0 && !card.hero { continue }
                        if card.aim > 0 { next.hurtHero(card.aim + bonus) }
                    } else if card.isSpell && foes[target].elusive { continue }
                    else if card.destroys { (next.foes[target].health, next.foes[target].shield) = (0, false) }
                    else if card.aim > 0 { Self.hurt(&next.foes[target], card.aim + bonus) }
                    else { continue }
                    if card.face > 0 { next.hurtHero(card.face + bonus) }
                    if card.wide > 0 { next.hurtHero(card.wide + bonus) }
                    for n in [card.wide, card.pack] where n > 0 { for foe in next.foes.indices { Self.hurt(&next.foes[foe], n + bonus) } }
                    if let fighter = card.fighter { next.fighters.append(fighter) } else { next.idle += min(room, card.summons + (card.isMinion ? 1 : 0)) }
                    guard card.few > 0 else {
                        next.bury()
                        best = max(best, next.most(&seen))
                        continue
                    }
                    // -1 is their hero.
                    let others = (target < 0 ? [] : [-1]) + next.foes.indices.filter { $0 != target }
                    let pairs = others.count <= 2 ? [others] : others.indices.flatMap { a in others.indices.filter { $0 > a }.map { [others[a], others[$0]] } }
                    best = max(best, pairs.map { pair in
                        var luck = next
                        for one in pair { if one < 0 { luck.hurtHero(card.few + bonus) } else { Self.hurt(&luck.foes[one], card.few + bonus) } }
                        luck.bury()
                        return luck.most(&seen)
                    }.min()!)
                }
            }
            let isFree = !foes.contains { $0.taunt }
            for (i, one) in fighters.enumerated() where one.uses > 0 {
                if isFree, one.hero {
                    var next = self
                    next.fighters[i].uses -= 1
                    next.hurtHero(one.attack)
                    best = max(best, next.most(&seen))
                }
                for foe in foes.indices where isFree || foes[foe].taunt {
                    var next = self
                    next.fighters[i].uses -= 1
                    next.fighters[i].health -= foes[foe].attack
                    Self.hurt(&next.foes[foe], one.attack, isDeadly: one.deadly)
                    if foes[foe].heals { next.dealt -= foes[foe].attack }
                    next.bury()
                    best = max(best, next.most(&seen))
                }
            }
            seen[self] = best
            return best
        }
    }

    static func everyWay() {
        var seed: UInt64 = 20261227
        func roll(_ range: ClosedRange<Int>) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return range.lowerBound + Int(seed >> 33) % range.count
        }
        func once(in n: Int) -> Bool { roll(1...n) == 1 }
        let cards: [(String, Play.Hand)] = [
            ("CATA_489", .init(aim: 4, wide: 2)), ("CORE_CS2_093", .init(wide: 2)), ("CORE_CS2_024", .init(aim: 3)), ("CORE_CS2_029", .init(aim: 6)),
            ("CORE_CS2_189", .init(isSpell: false, aim: 1)), ("CORE_CS1_130", .init(aim: 3, hero: false)), ("CORE_EX1_129", .init(pack: 1)),
            ("CORE_CS2_076", .init(destroys: true)), ("CORE_CS2_032", .init(pack: 5)), ("CORE_GIL_622", .init(isSpell: false, face: 3)),
            ("CS2_171", .init(isSpell: false, fighter: .init(attack: 1, health: 1))), ("TIME_855", .init(aim: 3, few: 2)),
            ("CATA_452t", .init(isSpell: false, fighter: .init(attack: 3, health: 2, hero: false))), ("JAIL_801", .init(aim: 4, counter: 1)), ("JAIL_801", .init(aim: 4, counter: 2))
        ]
        // Cheap ones that need a target or a place
        let small: [(String, Play.Hand)] = [
            ("CORE_SW_108", .init(aim: 2, hero: false)), ("CORE_CS1_130", .init(aim: 3, hero: false)), ("CORE_BOT_451", .init(summons: 2)), ("CORE_UNG_205", .init(isSpell: false, isMinion: true)),
            ("CORE_CS2_024", .init(aim: 3)), ("CORE_EX1_129", .init(pack: 1)), ("CORE_CS2_093", .init(wide: 2)), ("CATA_489", .init(aim: 4, wide: 2)), ("CS2_171", .init(isSpell: false, fighter: .init(attack: 1, health: 1)))
        ]
        // First the plain ones, then those with everything, those with cards in two halves, and those with hardly any targets and places.
        for (isPlain, isSplit, isTight, boards, enough) in [(true, false, false, 3000, 97), (false, false, false, 3000, 90), (true, true, false, 2000, 90), (true, true, true, 6000, 90)] {
            var same = 0
            for n in 0..<boards {
                let mana = roll(isSplit ? 6...10 : 3...10), fight = Fight(200, mana: mana)
                var play = Play(mana: mana)
                for _ in 0..<roll(0...(isPlain ? 2 : 3)) {
                    let foe = Play.Foe(attack: roll(0...4), health: roll(1...(isTight ? 3 : 6)), shield: once(in: isPlain ? 5 : 2), reborn: once(in: 6), heals: once(in: 6),
                                       taunt: isTight ? once(in: 3) : isPlain || !once(in: 4), elusive: (!isPlain || isTight) && once(in: 6))
                    play.foes.append(foe)
                    fight.foe(foe.attack, foe.health, ["DIVINE_SHIELD": foe.shield ? 1 : 0, "REBORN": foe.reborn ? 1 : 0, "LIFESTEAL": foe.heals ? 1 : 0, "ELUSIVE": foe.elusive ? 1 : 0], blocks: foe.taunt)
                }
                let taunts = play.foes.filter(\.taunt)
                for _ in 0..<roll(0...3) {
                    let hero = taunts.isEmpty || !once(in: 5)
                    let one = Play.Fighter(attack: roll(1...6), health: roll(1...6), uses: once(in: 4) ? 2 : 1, hero: hero, power: once(in: 5) ? 1 : 0, deadly: !isPlain && once(in: 6))
                    play.fighters.append(one)
                    fight.fighter(one.attack, one.health, ["WINDFURY": one.uses - 1, "SPELLPOWER": one.power, "RUSH": hero ? 0 : 1, "POISONOUS": one.deadly ? 1 : 0],
                                  error: hero ? nil : "REQ_MINION_TARGET")
                }
                if isTight, once(in: 2) {
                    play.idle = roll(3...(7 - play.fighters.count))
                    for _ in 0..<play.idle { fight.fighter(0, 3); fight.entries.removeLast() }
                }
                var row: [(name: String, card: Play.Hand)] = []
                for _ in 0..<roll(isSplit ? 1...3 : 0...3) {
                    var (name, card) = isTight ? small[roll(0...small.count - 1)] : cards[roll(0...cards.count - (isPlain ? 5 : 1))]
                    card.cost = isTight ? catalog.card(id: name)!.cost : max(catalog.card(id: name)!.cost, roll(0...4))
                    row.append((name, card))
                }
                if isSplit {
                    // A lower price is only trusted for one card, so there is one at most.
                    let cheap = once(in: isTight ? 2 : 4) ? roll(1...4) : 0
                    for pair in 1...(once(in: isTight ? 2 : 3) ? 2 : 1) {
                        let cost = once(in: 5) ? 5 : 4
                        row.insert(("CATA_489t", .init(cost: cheap == 2*pair-1 ? roll(0...4) : cost, aim: 4, pair: pair, own: once(in: 3) ? 1 : 0)), at: 0)
                        row.append(("CATA_489t2", .init(cost: cheap == 2*pair ? roll(0...4) : cost, wide: 2, pair: pair, own: once(in: 3) ? 1 : 0)))
                    }
                }
                for (place, one) in row.enumerated() {
                    let (name, card) = one
                    play.hand.append(card)
                    var more = card.pair > 0 ? ["SHATTERED": 1, "CREATOR": 9000 + card.pair, "TAG_SCRIPT_DATA_NUM_3": catalog.card(id: "CATA_489")!.dbfId] : [:]
                    (more["ZONE_POSITION"], more["CURRENT_SPELLPOWER_BASE"]) = (place + 1, card.own)
                    fight.hold(name, card.cost, (card.fighter.map { ["ATK": $0.attack, "HEALTH": $0.health, $0.hero ? "CHARGE" : "RUSH": 1] } ?? [:])
                                .merging(["TAG_SCRIPT_DATA_NUM_1": card.counter]) { $1 }.merging(more) { $1 },
                               targets: zip(fight.walls, taunts).filter { !(card.isSpell && $0.1.elusive) }.map(\.0), hero: card.hero && !card.destroys ? "NONE" : "REQ_MINION_TARGET")
                }
                if isTight, once(in: 2) { play.boost = roll(1...2) }
                if !isPlain {
                    if once(in: 4) {
                        play.fighters.append(.init(attack: roll(1...5), health: 100))
                        fight.arm(play.fighters.last!.attack)
                    }
                    if once(in: 8) { play.shield = true; fight.t.tag(theirHero, "DIVINE_SHIELD", 1) }
                    if once(in: 4) { play.boost = roll(1...3) }
                }
                fight.begin()
                if play.boost > 0 { fight.boost(play.boost) }
                fight.t.mine("CURRENT_SPELLPOWER_BASE", play.fighters.reduce(play.boost) { $0 + $1.power })
                var seen: [Play: Int] = [:]
                let most = play.most(&seen), line = fight.line
                check(line.map { $0.damage <= most } == true, "Board \(n): \(line?.damage ?? -1), but no more than \(most) is possible. \(play)")
                if line?.damage == most { same += 1 }
            }
            print("Boards played out\(isSplit ? " with split cards" : ""): \(same) of \(boards) just as much, the others less")
            check(same * 100 >= boards * enough, "Too little too often")
        }
    }

    // MARK: Real games

    static func logs(_ root: URL) throws {
        struct Game { var start = "", turn = 0, lethal: [(turn: Int, note: Lethal.Note, line: Lethal.Line)] = [], moments: [String] = [] }
        var games: [(Game, MatchOutcome)] = [], count: [String: Int] = [:]
        func number(_ text: Substring, _ marker: String) -> Int? {
            text.range(of: marker, options: .literal).flatMap { Int(text[$0.upperBound...].prefix { $0.isNumber }) }
        }
        func entity(_ text: Substring) -> Int? { text.hasPrefix("[") ? number(text, " id=") : Int(text.prefix { $0.isNumber }) }
        func after(_ text: String, _ marker: String) -> Substring? { text.range(of: marker, options: .literal).map { text[$0.upperBound...] } }

        for folder in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).sorted(by: { $0.path < $1.path })
        where folder.lastPathComponent.hasPrefix("Hearthstone_") {
            var engine: Engine?, game = Game(), depth = 0, listing = false
            var deed: (before: Combat, isAttack: Bool, id: Int, target: Int, hitsHero: Bool)?
            var costs: [Int: Int] = [:], current: Int?, tooDear: [Int] = []
            func close() {
                if let engine { games.append((game, engine.snapshot().outcome)) }
                engine = nil
            }
            func look(_ moment: String) {
                guard let engine, let combat = engine.snapshot().combat else { return }
                let lethal = Lethal(combat, text: text)
                count["looks", default: 0] += 1
                if let line = lethal.ours, [.enough, .secret, .unsure].contains(line.note) { game.lethal.append((game.turn, line.note, line)) }
                if moment != "block" { game.moments.append("\(moment) \(game.turn) ours \(lethal.ours.map { "\($0.damage)/\($0.health)" } ?? "-") theirs \(lethal.theirs.map { "\($0.damage)/\($0.health) \($0.note)" } ?? "-")") }
            }
            try LogFeed(directory: folder).poll { event in
                switch event {
                case .reset: close()
                case .start(_, let queue):
                    close()
                    (game, depth, deed, costs, tooDear, listing) = (Game(), 0, nil, [:], [], false)
                    engine = Engine(catalog: catalog, deck: queue.flatMap { try? catalog.decode($0.code) })
                case .line(let text):
                    if text.contains("CREATE_GAME") { game.start = String(text.dropFirst(2).prefix(5)) }
                    if text.contains("GameState.DebugPrintOptions()") {
                        listing = true
                        if text.contains("error=REQ_ENOUGH_MANA"), let id = after(text, " mainEntity=").flatMap(entity) { tooDear.append(id) }
                    } else if listing {
                        // The game itself says which cards are too expensive.
                        listing = false
                        look("options")
                        if let combat = engine?.snapshot().combat {
                            // A rewind lists the players anew, without the number behind their names.
                            if game.start == "20:44", ["20:54:55", "20:55:10"].contains(String(text.dropFirst(2).prefix(8))) {
                                count["rewinds", default: 0] += 1
                                check(combat.mana == 10, "\(combat.mana) mana after a rewind")
                            }
                            for cost in tooDear.compactMap({ costs[$0] }) {
                                count["too dear", default: 0] += 1
                                check(cost > combat.mana, "\(game.start) turn \(game.turn): \(combat.mana) mana, but a card for \(cost) can't be played")
                            }
                        }
                        tooDear = []
                    }
                    guard let body = after(text, "GameState.DebugPrintPower() - ")?.drop(while: { $0 == " " }) else { engine?.consume(text); return }
                    if body.hasPrefix("TAG_CHANGE Entity=GameEntity tag=STEP value=MAIN_END") { look("end") }
                    if body.hasPrefix("TAG_CHANGE Entity=GameEntity tag=TURN value=") { game.turn = number(body, " value=") ?? 0 }
                    if body.hasPrefix("tag=COST value="), let current { costs[current] = number(body, "value=") }
                    else if body.hasPrefix("TAG_CHANGE "), body.contains(" tag=COST "), let id = after(String(body), "Entity=").flatMap(entity) { costs[id] = number(body, "value=") }
                    else if !body.hasPrefix("tag=") { current = body.contains("_ENTITY - ") ? number(body, " id=") ?? number(body, "Entity=") ?? number(body, " ID=") : nil }
                    if body.hasPrefix("BLOCK_START ") {
                        if depth == 0, let before = engine?.snapshot().combat, let id = after(text, " Entity=").flatMap(entity),
                           body.contains("BlockType=ATTACK") || body.contains("BlockType=PLAY") {
                            deed = (before, body.contains("BlockType=ATTACK"), id, after(text, " Target=").flatMap(entity) ?? 0, after(text, " Target=[")?.contains("zonePos=0 cardId=HERO_") == true)
                        }
                        depth += 1
                    }
                    engine?.consume(text)
                    guard body.hasPrefix("BLOCK_END") else { return }
                    look("block")
                    depth = max(0, depth - 1)
                    guard depth == 0, let (before, isAttack, id, target, hitsHero) = deed else { return }
                    deed = nil
                    guard let now = engine?.snapshot().combat else { return }
                    // Taunts fall when we say so.
                    if before.isOurTurn, let wall = before.theirs.walls.first(where: { $0.entityID == target }), !wall.shielded, !wall.reborn {
                        let attack = before.attacks?.first { $0.entityID == id && $0.targets.contains(target) }, move = before.moves.first { $0.entityID == id && $0.targets.contains(target) }
                        let burn = move.flatMap { Burn(Self.text($0.card.id) ?? "", kind: $0.kind) }
                        let sure = attack?.damage ?? burn.map { $0.destroys ? 1000 : $0.aim > 0 ? $0.aim + (move!.kind == "SPELL" ? before.spellDamage + move!.spellDamage : 0) : 0 } ?? 0
                        if sure > 0 { count["hits on taunts", default: 0] += 1 }
                        if sure >= wall.health {
                            // The game buries them in a block of its own.
                            let left = now.theirs.walls.first { $0.entityID == target }?.health ?? 0
                            check(left <= 0, "\(game.start) turn \(game.turn): \(wall.card.name) with \(wall.health) has survived \(sure)")
                            count["taunts gone", default: 0] += 1
                        }
                    }
                    let lost = before.theirs.health - now.theirs.health, taken = before.mine.health - now.mine.health
                    if isAttack, hitsHero, before.isOurTurn {
                        let known = before.attacks?.first { $0.entityID == id }
                        check(known?.damage == lost, "\(game.start) turn \(game.turn): our attack of \(known?.damage ?? -1) took \(lost)")
                        count["our attacks", default: 0] += 1
                    } else if isAttack, hitsHero {
                        let known = before.threat.first { $0.entityID == id }
                        check(known.map { $0.damage <= taken } == true, "\(game.start) turn \(game.turn): their attack of \(known?.damage ?? -1) took \(taken)")
                        count["their attacks", default: 0] += 1
                    } else if let move = before.moves.first(where: { $0.entityID == id }), let burn = Burn(Self.text(move.card.id) ?? "", kind: move.kind), hitsHero || burn.aim == 0 && !burn.destroys {
                        let sure = [hitsHero ? burn.aim : 0, burn.face, burn.wide].filter { $0 > 0 }.reduce(0) { $0 + $1 + (move.kind == "SPELL" ? before.spellDamage + move.spellDamage : 0) }
                        check(sure <= lost, "\(game.start) turn \(game.turn): \(move.card.name) took \(lost) instead of \(sure)")
                        count["cards", default: 0] += 1
                    }
                }
            }
            close()
        }
        func turnsWon(_ game: Game, _ outcome: MatchOutcome, _ turn: Int) -> String { outcome == .won && turn == game.turn ? "won then" : "\(outcome) in turn \(game.turn)" }
        // Whoever was told so has won, in that very turn. The other notes promise nothing.
        var shown: [String] = []
        for (game, outcome) in games {
            for (turn, note, line) in game.lethal where note == .enough {
                check(outcome == .won && turn == game.turn, "\(game.start) turn \(turn): \(note) with \(line.damage) against \(line.health), but \(outcome) in turn \(game.turn)")
            }
            for (n, one) in game.lethal.enumerated() where n == 0 || game.lethal[n - 1].turn != one.turn || game.lethal[n - 1].note != one.note {
                shown.append("\(game.start) turn \(one.turn) \(one.note) \(one.line.damage)/\(one.line.health)")
                print(shown.last!, turnsWon(game, outcome, one.turn))
            }
        }
        print("games", games.count, "lethal", shown.count, count.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: " "))
        guard root.lastPathComponent == "炉边记牌-测试日志" else { return }
        func moments(_ start: String, _ turn: Int, _ kind: String = "options") -> [String] {
            games.first { $0.0.start == start && $0.0.moments.contains { $0.hasPrefix("\(kind) \(turn) ") } }?.0.moments.filter { $0.hasPrefix("\(kind) \(turn) ") } ?? []
        }
        // In 08:41, the only way led through two taunts with a Deathrattle that hits somebody at random. It hit the wrong one.
        check(games.count == 18 && shown == ["08:41 turn 21 unsure 75/27", "20:28 turn 17 secret 8/6", "02:53 turn 13 unsure 20/13", "02:53 turn 13 enough 19/13"], "Games in the backup: \(shown)")
        check(moments("20:28", 17).contains { $0.contains("ours 9/6 ") }, "\(moments("20:28", 17))")
        check(moments("02:53", 13).contains { $0.contains("ours 19/13 ") }, "\(moments("02:53", 13))")
        check(moments("08:27", 18).first?.contains("ours 8/10 ") == true, "\(moments("08:27", 18))")
        check(moments("08:48", 22, "end").first?.contains("theirs 22/22 enough") == true, "\(moments("08:48", 22, "end"))")
        print("Moments of the backup passed")
    }
}
