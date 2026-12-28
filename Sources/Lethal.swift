import Foundation

/// Damage that a card is sure to deal, to the enemy hero or to minions in its way, read from its Chinese text.
/// Whatever isn't understood gives nothing: too little is fine, too much is not.
struct Burn: Equatable {
    /// Some others, picked at random. Nobody is left out if there are no more than that.
    struct Few: Equatable {
        let damage: Int
        let count: Int
        let hero: Bool // may be among them
    }
    var aim = 0 // to the target that has to be chosen
    var destroys = false // a chosen minion, whatever its health
    var face = 0 // to the enemy hero, no matter who is chosen
    var wide = 0 // to everyone on the other side
    var pack = 0 // to every minion on the other side
    var few: Few?
    var last = false // what else it does could spoil whatever comes after it
    var changes = false // turns into a minion once enough spells were cast
    var splash = false // may hurt minions, even if the hero is chosen

    private static let keywords = "(吸血|裂变|已裂变|回溯|兆示|嘲讽|冲锋|突袭|奇闻|预备|扰魔|圣盾|风怒|潜行|复生|可交易)[。，]?"
    /// Side effects that can't lower the damage of anything that follows.
    private static let harmless = [
        "则?再?抽(一|两|三|五|\\d)张[^。，]*", "(随机)?召唤(?![^。，]*(替换|对手|敌方))[^。，]*", "获得\\d+点护甲值",
        "(随机)?使(你的|一个友方|你手牌)[^。，]*获得[^。，]*", "本随从获得[^。，]*", "获得其生命值",
        "在本回合中", "(随机)?冻结[^。，]*", "使其冻结", "过载：（\\d+）", "发现[^。，]*", "(随机)?获取[^。，]*", "灌注你的英雄技能", "复原你的英雄技能",
        "为(你的英雄|所有友方角色)恢复\\d+点生命值", "(随机)?将[^。，]*(置入你的手牌|洗入你的牌库)",
        "如果[^。，]*", "(连击|延系|流放)：", "每使用过一位", "重复一次", "则?改为造成\\d+点(伤害)?", "改为对所有敌人造成伤害", "则?改为消灭该随从",
        "(再|随机)?对[^。，]*(敌人|敌方角色|敌方英雄|敌方随从|相邻的随从)造成\\d+点伤害", "随机消灭[^。，]*敌方随从",
        "使用?一次", "（还可使用[^）]*）", "则?(本牌的)?法力值消耗(为|减少)（\\d+）点", "（施放\\d+个法术以获得吸血。）"
    ].joined(separator: "|")
    /// Not "an undamaged minion" and the like, which it may no longer be by then.
    private static let minion = "一个(敌方|受伤的|受伤的敌方|具有随从类型的敌方)?随从"
    private static let amount = "造成(\\d+)点伤害(?!，?(随机)?分配)" // not split between everyone, or said in some other way
    private static let everyone = "(所有敌人|所有敌方角色)", hero = "敌方英雄", others = "所有敌方随从"

    private static func groups(_ pattern: String, in text: String) -> [String]? {
        guard let match = try? NSRegularExpression(pattern: pattern).firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }

    init?(_ text: String, kind: String) {
        let plain = text.filter { !$0.isWhitespace }
        guard ["MINION", "SPELL", "HERO_POWER"].contains(kind) else { return nil }
        let start = kind == "HERO_POWER" ? "^(?:英雄技能)?" : "^(?:\(Self.keywords))*" + (kind == "MINION" ? "战吼：" : "")
        var length = 0
        func first(_ pattern: String) -> Int? {
            guard let found = Self.groups("\(start)(?:\(pattern))", in: plain) else { return nil }
            length = found[0].count
            return found.last { !$0.isEmpty && $0.allSatisfy(\.isNumber) }.flatMap(Int.init) ?? 0
        }
        if let n = first("(?:对一个(?:敌人|角色|敌方角色))?" + Self.amount) ?? first("对\(Self.minion)" + Self.amount) { aim = n }
        else if first("消灭\(Self.minion)(?=[。，并]|$)") != nil { destroys = true }
        else if let n = first("对\(Self.everyone)" + Self.amount) { (wide, splash) = (n, true) }
        else if let n = first("对\(Self.hero)" + Self.amount) { face = n }
        else if let n = first("对\(Self.others)" + Self.amount) { (pack, splash) = (n, true) }
        else { return nil }

        // What else happens in any case: the rest of the sentence, or one of its own without a condition.
        let more = String(plain.dropFirst(length)), next = "(?:^，?(?:并|然后)?|。)(?:再)?"
        func later(_ whom: String) -> Int { Self.groups(next + "对\(whom)" + Self.amount, in: more).flatMap { $0.compactMap(Int.init).first } ?? 0 }
        wide += later(Self.everyone)
        face += later(Self.hero)
        pack += later(Self.others)
        if let found = Self.groups(next + "随机对(一|两|三)个(其他敌人|敌方随从)" + Self.amount, in: more), let n = Int(found[3]) {
            few = Few(damage: n, count: ["一", "两", "三"].firstIndex(of: found[1])! + 1, hero: found[2] == "其他敌人")
        }
        splash = splash || more.contains("伤害") || more.contains("消灭")
        changes = more.range(of: "施放\\d+个法术以变为随从牌", options: .regularExpression) != nil
        last = !changes && more.range(of: "^([。，；！]|并|\(Self.harmless))*$", options: .regularExpression) == nil
    }

    /// For a card that deals no damage: whether all it does is on that list, now and later.
    static func isHarmless(_ text: String) -> Bool {
        text.filter { !$0.isWhitespace }.range(of: "^(战吼：|亡语：|[。，；！]|并|其|\(keywords)|\(harmless))*$", options: .regularExpression) != nil
    }
}

/// How to get all taunts out of the way for as little as possible.
private struct Siege {
    struct Wall {
        let id: Int
        var health: Int
        var shielded: Bool
        var early: Int? // its health, if a card has broken the shield before anything hit everyone
        let attack: Int
        let heals: Bool // their hero, with the damage it deals
        let isWild: Bool // nobody who attacks it can go on, or knows how much it hurts
        /// Something had to hit everyone before this is what's left, so that card can't be aimed at it as well.
        var isLate = false
    }
    struct Tool: Equatable {
        var damage: Int
        var face: Int // what each use of it takes from the hero
        let isCard: Bool // so nothing hits back
        var sweeps = false // hits everyone right after its target
        var bonus = 0 // the part of the damage that needs those with Spell Damage to be alive
        var turn: Int? = nil // for spells: which one it has to be, or `anyTurn`
        var targets: [Int]? = nil // anyone, if nil
        var kills = false // whatever isn't shielded
        var destroys = false // even that
        var uses = 1
        var life = 0
        var isHero = false
        var mustLive = false // its death would change something
        var isSteady = true // the next attack will be like the first
    }
    /// For spells that can be cast after all those with a place of their own.
    static let anyTurn = Int.max
    /// For cards that have to come before one that isn't whole until then.
    static let before = Int.max - 1
    let walls: [Wall]
    let tools: [Tool] // those that give up the least come first
    private(set) var cost: Int
    private(set) var found = false
    private var uses: [Int], life: [Int]
    private var steps: Int

    /// The least damage to the hero that has to be given up, if that is below `limit`.
    static func cost(_ walls: [Wall], _ tools: [Tool], below limit: Int, steps: inout Int) -> Int? {
        guard limit > 0 else { return nil }
        guard !walls.isEmpty else { return 0 }
        var siege = Siege(walls: walls, tools: tools.sorted { ($0.face, -$0.damage, $0.life) < ($1.face, -$1.damage, $1.life) }, below: limit, steps: min(steps, 4000))
        let before = siege.steps
        siege.approach(0, 0)
        steps -= before - siege.steps
        return siege.found ? siege.cost : nil
    }

    private init(walls: [Wall], tools: [Tool], below limit: Int, steps: Int) {
        (self.walls, self.tools, cost, self.steps) = (walls, tools, limit, steps)
        uses = tools.map(\.uses)
        life = tools.map(\.life)
    }

    private mutating func approach(_ n: Int, _ spent: Int) {
        guard n < walls.count else {
            if spent < cost { (cost, found) = (spent, true) }
            return
        }
        let wall = walls[n]
        hit(n, wall.health, wall.shielded, from: 0, spent, isLate: wall.isLate, isWorn: false, turn: wall.isLate ? Self.anyTurn : 0)
        if let early = wall.early { hit(n, early, true, from: 0, spent, isLate: false, isWorn: false, turn: 0, cardFirst: true) }
    }

    /// Goes through what may hit the wall next. Looking at too many ways only means that we may miss the best one.
    /// Where the order matters, `turn` says which spells may still come.
    private mutating func hit(_ n: Int, _ health: Int, _ shielded: Bool, from start: Int, _ spent: Int, isLate: Bool, isWorn: Bool, turn: Int, cardFirst: Bool = false) {
        guard spent < cost, steps > 0 else { return }
        steps -= 1
        if health <= 0 && !shielded { return approach(n + 1, spent) }
        let wall = walls[n]
        for i in start..<tools.count where uses[i] > 0 {
            let tool = tools[i]
            // One of the same kind was tried just now.
            if i > start, uses[i - 1] == uses[i], life[i - 1] == life[i], tools[i - 1] == tool { continue }
            if let targets = tool.targets, !targets.contains(wall.id) { continue }
            if cardFirst && !tool.isCard || isLate && tool.sweeps { continue }
            if let its = tool.turn, its < turn { continue }
            var price = tool.face
            let before = (uses[i], life[i])
            if tool.isCard {
                uses[i] = 0
            } else {
                let lives = !wall.isWild && life[i] > wall.attack
                if !lives && (tool.mustLive || tool.isHero) { continue }
                if !lives || !tool.isSteady { price *= uses[i] }
                if wall.heals { price += wall.attack }
                uses[i] = lives && tool.isSteady ? uses[i] - 1 : 0
                life[i] -= wall.attack
            }
            if shielded && !tool.destroys {
                // Cards come before attacks, except after one that broke the shield. Whoever did may have taken a bonus along.
                hit(n, health, false, from: 0, spent + price, isLate: isLate, isWorn: !tool.isCard, turn: tool.isCard ? tool.turn ?? turn : Self.anyTurn)
            } else {
                let damage = tool.damage - (isWorn ? tool.bonus : 0)
                hit(n, tool.kills || tool.destroys ? 0 : health - damage, false, from: i, spent + price, isLate: isLate, isWorn: isWorn, turn: turn)
            }
            (uses[i], life[i]) = before
        }
    }
}

/// Adds up what each side can do to the other hero.
struct Lethal: Equatable {
    enum Note: Equatable {
        case short(Int) // this much is missing
        case enough
        case secret, taunt // would be enough, if it weren't for these
        case unsure // enough on paper, but some card in play may prevent it
        case none
    }
    struct Line: Equatable {
        let damage: Int
        let health: Int
        let note: Note
    }
    var ours: Line? = nil // nil in the opponent's turn
    var theirs: Line? = nil

    /// For the preview, as a match begins.
    static var opening: Lethal {
        var start = Lethal(nil) { _ in nil }
        start.ours = Line(damage: 0, health: 30, note: .short(30))
        start.theirs = Line(damage: 0, health: 30, note: .none)
        return start
    }

    init(_ combat: Combat?, text: (String) -> String?) {
        guard let combat else { return }
        func plain(_ id: String) -> String { (text(id) ?? "").filter { !$0.isWhitespace } }
        func any(_ side: Combat.Side, _ pattern: String) -> Bool {
            side.inPlay.contains { plain($0).range(of: pattern, options: .regularExpression) != nil }
        }
        theirs = Self.threat(combat, plain: plain, any: any)
        if combat.attacks != nil { ours = Self.reach(combat, plain: plain, any: any) }
    }

    /// Cards that change what happens when a hero is about to be hurt.
    private static let protection = "你的英雄(每次只会|免疫|即将受到|受到(?!治疗|等同))|每次只会受到|复活你的英雄|致命伤害"
    /// Whatever happens as soon as something else does, leaving aside the ends of turns.
    private static let trigger = "(每当|每次|在|当)(?!你的回合|你的下)[^。：]*，[^。]*"

    /// Makes everyone miss, on both sides.
    private static let confusion = "所有角色都会随机选择目标"
    /// Lets each hero be hurt only once in a turn, on both sides.
    private static let once = "一方英雄受到伤害后"

    /// Whether a side has such a card, or a shield that takes more than one hit.
    private static func isGuarded(_ side: Combat.Side, any: (Combat.Side, String) -> Bool) -> Bool {
        any(side, protection) || side.shielded && any(side, "你的圣盾")
    }

    /// The damage that an attacker really does to a hero.
    private static func hit(_ attack: Combat.Attack, of side: Combat.Side, plain: (String) -> String) -> Int {
        guard side.inPlay.contains(attack.card.id) else { return attack.damage } // silenced
        let text = plain(attack.card.id)
        if text.range(of: "(^|。|嘲讽)无法攻击|对英雄造成伤害时，改为|双方[^。]*吸血", options: .regularExpression) != nil { return 0 }
        return attack.damage
    }

    /// What could happen on a side when one of its minions is hurt or dies.
    private static let reactions = "死亡|护甲|恢复|受到伤害"
    /// Cards for their owner don't matter anymore, as long as that is all.
    private static let rattle = "亡语(?!：(?![^。]*(召唤|护甲|恢复|伤害|嘲讽|免疫|攻击|消灭|随从获得))(随机)?(获取|发现|将[^。]*(置入(你的)?手牌|洗入你的牌库|置于你的牌库)))"
    /// Leaving aside what only happens in its owner's turn, or in the hand.
    private static let upsets = "(每当|每次|在|当)(?!你的|你手|你(使用|施放|召唤|抽|获得|弃|发现|预备|消耗|对|裂变|治疗)|本回合|本局|本随从(攻击|存活|从战场)|每个|(本|此|这张)?牌在|对手的?回合)[^。：]*，"
        + "|(最多|只会|只能)[^。]*受到|受到[^。]*(减少|降低|最多|改为)|(?<!回合后)唤醒(?!时)"

    /// Whether taunts can be told to fall just by their numbers: nothing on their side may react to it, or change what it takes.
    /// Those next to them only matter when they get hit as well.
    private static func isCalm(_ side: Combat.Side, splash: Bool, plain: (String) -> String) -> Bool {
        // A Battlecry is over, but may have brought a Deathrattle that the card doesn't tell.
        func lasting(_ id: String) -> String {
            plain(id).replacingOccurrences(of: "战吼：.*?(?=。|！|(?<!“)亡语：|$)", with: "", options: .regularExpression)
        }
        return !side.lurks && side.walls.allSatisfy { $0.card.dbfId != 0 && (!$0.rattles || lasting($0.card.id).contains("亡语")) } && !side.inPlay.contains {
            let text = lasting($0)
            return text.range(of: reactions + "|" + upsets, options: .regularExpression) != nil
                || (splash || !side.others.contains($0)) && text.range(of: rattle, options: .regularExpression) != nil
        }
    }

    /// The taunts of a side, after some damage that hits every one of them. Nil if nobody can tell what it takes.
    private static func walls(_ side: Combat.Side, after hits: [Int] = [], breakFirst: Bool = false, plain: (String) -> String) -> [Siege.Wall]? {
        // Some come back as strong as they were, with whatever they had been given. One of these texts was never translated.
        if side.walls.contains(where: \.reborn), side.inPlay.contains(where: { plain($0).range(of: "复生时会具有|withfullHealth", options: .regularExpression) != nil }) { return nil }
        let sturdy = side.inPlay.contains { plain($0).contains("你的圣盾") }
        // The harmless ones first, so that whoever attacks twice is still there for the second.
        return side.walls.sorted { ($0.attack, $0.entityID) < ($1.attack, $1.entityID) }.flatMap { wall -> [Siege.Wall] in
            let text = plain(wall.card.id), all = hits.reduce(0, +)
            // The shield may have taken the biggest one.
            let left = wall.health - all + (wall.shielded ? hits.max() ?? 0 : 0)
            let wild = wall.isDeadly || text.range(of: "冻结|受伤时|对手的回合拥有", options: .regularExpression) != nil
            var result: [Siege.Wall] = []
            if wall.shielded && sturdy {
                result = [Siege.Wall(id: wall.entityID, health: 1000, shielded: true, attack: wall.attack, heals: true, isWild: true)]
            } else if left > 0 || wall.shielded && hits.isEmpty {
                result = [Siege.Wall(id: wall.entityID, health: left, shielded: wall.shielded && hits.isEmpty,
                                     early: wall.shielded && !hits.isEmpty && breakFirst ? wall.health - all : nil,
                                     attack: wall.attack, heals: wall.lifesteal, isWild: wild, isLate: wall.shielded && !hits.isEmpty)]
            }
            // It comes back as printed, with 1 health. What hit everyone is over by then.
            if wall.reborn {
                result.append(Siege.Wall(id: wall.entityID, health: 1, shielded: text.contains("圣盾"), attack: wall.attack, heals: wall.lifesteal, isWild: true,
                                         isLate: true))
            }
            return result
        }
    }

    /// Attackers of a side, as something to use on taunts. `face` is what each hit would do to the hero.
    private static func tool(_ attack: Combat.Attack, damage: Int, face: Int, of side: Combat.Side, targets: [Int]?, plain: (String) -> String) -> Siege.Tool {
        let text = side.inPlay.contains(attack.card.id) || attack.life > 0 && !attack.isHero ? plain(attack.card.id) : ""
        // A weapon may do something as it breaks, or somebody needs it.
        let breaks = attack.isHero && (plain(attack.card.id).contains("亡语") || side.inPlay.contains { plain($0).contains("装备着武器") })
        let binds = side.inPlay.contains { plain($0).range(of: "死亡|相邻|最左|最右|每有|控制|数量|当你拥有法术伤害", options: .regularExpression) != nil }
        return Siege.Tool(damage: damage, face: face, isCard: false, targets: targets, kills: attack.isDeadly && damage > 0, uses: attack.times,
                          life: breaks ? 0 : attack.life, isHero: attack.isHero,
                          mustLive: attack.rattles || binds || text.range(of: "亡语|其他|相邻|所有|你的[^。]*(拥有|获得|减少)", options: .regularExpression) != nil,
                          isSteady: text.range(of: "攻击|受到伤害", options: .regularExpression) == nil)
    }

    private static func threat(_ c: Combat, plain: (String) -> String, any: (Combat.Side, String) -> Bool) -> Line {
        var hits: [Int] = [], tools: [Siege.Tool] = []
        for attack in c.threat {
            var damage = attack.damage
            // Some are only this strong while it is our turn.
            if c.isOurTurn, c.theirs.inPlay.contains(attack.card.id),
               let bonus = plain(attack.card.id).range(of: "(?<=在你对手的回合拥有\\+)\\d+", options: .regularExpression) {
                damage = max(0, damage - (Int(plain(attack.card.id)[bonus]) ?? 0))
            }
            let face = hit(attack, of: c.theirs, plain: plain) == 0 ? 0 : damage
            hits += Array(repeating: face, count: attack.times)
            tools.append(tool(attack, damage: damage, face: face, of: c.theirs, targets: nil, plain: plain))
        }
        let isOnce = any(c.mine, once) || any(c.theirs, once)
        var total = isOnce ? hits.max() ?? 0 : hits.reduce(0, +) - (c.mine.shielded ? hits.max() ?? 0 : 0)
        var note = Note.none
        if c.mine.health > 0, total >= c.mine.health {
            var isBlocked = c.mine.taunt && !any(c.theirs, "无视嘲讽"), steps = 20000
            // Some of them may get rid of the taunts first, and the others are still enough.
            if isBlocked, !isOnce, !c.mine.walls.isEmpty, isCalm(c.mine, splash: false, plain: plain), !any(c.theirs, stirring), !any(c.theirs, "对你的英雄造成"),
               let walls = walls(c.mine, plain: plain), let cost = Siege.cost(walls, tools.map { tool in
                   var tool = tool
                   if tool.isHero, tool.life > 0 { tool.life = c.theirs.health }
                   return tool
               }, below: total - c.mine.health + 1, steps: &steps) {
                total -= cost
                isBlocked = false
            }
            if isOnce || any(c.mine, confusion) || any(c.theirs, confusion) { note = .unsure }
            else if isBlocked { note = .taunt }
            else if c.mine.secrets > 0 { note = .secret }
            else { note = c.mine.immune || isGuarded(c.mine, any: any) ? .unsure : .enough }
        }
        return Line(damage: total, health: c.mine.health, note: note)
    }

    /// Our own cards that hurt minions on the way, whether we cast, attack, heal or gain armor.
    private static let stirring = trigger + "(攻击(?!力)|伤害|消灭|施放)|Whenplayed,deal"

    /// A card of ours that can hit the hero or the taunts.
    private struct Pick {
        let move: Combat.Move
        let isSpell: Bool
        let isLast: Bool // it could spoil the cards after it
        let changes: Bool
        var splash: Bool
        let summons: Int // at most
        var isStep = false // can be played on the way to another card
        var isEarly = false // as a step only if it comes first, for as long as there is somebody to use it on
        var hits: [Int] = [] // on the hero, unless its target is a taunt
        var aim = 0 // the first of those, if it can be used on a taunt instead
        var sweep: [Int] = [] // on every taunt
        var tool: Siege.Tool? // without Spell Damage
        var toolBonus = true
        var strike: Combat.Attack?
        var face = 0 // what its attack does to the hero
        var isIdle: Bool { hits.isEmpty && sweep.isEmpty && tool == nil && strike == nil }
    }

    /// How many places on the board a card may take, besides its own.
    private static func summons(_ text: String) -> Int {
        let parts = text.components(separatedBy: "召唤").dropFirst()
        guard let first = parts.first else { return 0 }
        return parts.count > 1 ? 7 : ["一", "两", "三", "四", "五", "六"].firstIndex { first.hasPrefix($0) }.map { $0 + 1 } ?? 7
    }

    /// Whether a spell that deals no damage by itself may need somebody it can be used on.
    private static func needsTarget(_ text: String) -> Bool {
        text.filter { !$0.isWhitespace }.replacingOccurrences(of: "召唤[^。，]*", with: "", options: .regularExpression)
            .range(of: "冻结|造成|消灭|个(友方|敌方|受伤的)?随从(?!牌)|个(敌人|角色)|本随从", options: .regularExpression) != nil
    }

    private static func reach(_ c: Combat, plain: (String) -> String, any: (Combat.Side, String) -> Bool) -> Line {
        // With an empty deck or little health, drawing a card is such a risk.
        // So are cards that were shuffled in: some hurt when drawn, and draw the next one.
        let frail = c.deckCount == 0 || c.mine.health <= 5 || c.strangers > 0
        let sleeps = any(c.mine, "使用一张随从牌后[^。]*(休眠|对其造成)")
        let isBlocked = !c.theirs.walls.isEmpty
        // Some cards only become whole once others were played, so those count even if they hurt nobody.
        let needed = Set(c.moves.flatMap { $0.between ?? [] })
        var picks: [Pick] = c.moves.compactMap { move -> Pick? in
            let text = plain(move.card.id), burn = Burn(text, kind: move.kind)
            var pick = Pick(move: move, isSpell: move.kind == "SPELL", isLast: move.kind != "HERO_POWER" &&
                                (burn?.last == true || text.contains("弃") || frail && text.contains("抽")),
                            changes: burn?.changes == true, splash: burn?.splash == true,
                            summons: move.card.id.hasPrefix("MEND_502") ? 7 : summons(text)) // that one may work several times
            let own = pick.isSpell ? move.spellDamage : 0
            if let burn {
                if burn.aim > 0, move.hitsHero { pick.hits.append(burn.aim + own) }
                if !c.theirs.immune { pick.hits += [burn.face, burn.wide].filter { $0 > 0 }.map { $0 + own } }
                if isBlocked, !pick.isLast {
                    pick.sweep = [burn.wide, burn.pack].filter { $0 > 0 }.map { $0 + own }
                    var damage = burn.aim + own, face = move.hitsHero ? damage : 0
                    if let few = burn.few, c.theirs.minions <= few.count {
                        pick.sweep.append(few.damage + own)
                        // Whoever is chosen isn't among the others. The hero is, when it isn't the target.
                        if few.hero { (damage, face, pick.toolBonus) = (burn.aim - few.damage, burn.aim - few.damage, false) }
                    }
                    if burn.aim > 0 || burn.destroys, !move.targets.isEmpty, pick.toolBonus || !c.theirs.walls.contains(where: \.shielded) {
                        pick.tool = Siege.Tool(damage: damage, face: face, isCard: true, sweeps: !pick.sweep.isEmpty, targets: move.targets, destroys: burn.destroys)
                    }
                }
            }
            if let strike = move.strike, !sleeps, !text.contains("休眠"), text.range(of: "(^|。|嘲讽)无法攻击", options: .regularExpression) == nil {
                // Only what is left after its Battlecry counts.
                if strike.hitsHero, !text.contains("对英雄造成伤害时，改为"), !text.contains("无法攻击") { pick.face = strike.damage }
                let isPlain = burn?.last == false || text.range(of: "^(突袭|冲锋|嘲讽|吸血|圣盾|风怒|扰魔|复生|潜行|剧毒|[。，])*$", options: .regularExpression) != nil
                if pick.face > 0 || isBlocked && isPlain && !pick.isLast { pick.strike = strike }
                if !isPlain || pick.isLast { pick.strike?.targets = [] }
            }
            guard needed.contains(move.entityID) else { return pick.isIdle ? nil : pick }
            let isPlain = burn.map { !$0.changes && ($0.aim == 0 && !$0.destroys || move.hitsHero || move.hitsMinion == true) } ?? Burn.isHarmless(text)
            let isKnown = move.card.dbfId != 0 && (move.kind == "MINION" || move.kind == "SPELL" || move.kind == "WEAPON" && !isBlocked)
            pick.isStep = isPlain && isKnown && !pick.isLast
            // A spell can't be cast without a target. Battlecries do without.
            if pick.isSpell {
                pick.isEarly = burn.map { ($0.aim > 0 || $0.destroys) && !move.hitsHero } ?? (Self.needsTarget(text) && !move.hitsHero)
            }
            // It may have to be used on a minion, or hurt one later.
            pick.splash = pick.splash || burn.map { ($0.aim > 0 || $0.destroys) && !move.hitsHero } ?? (text.contains("伤害") || text.contains("消灭"))
            return pick.isIdle && !pick.isStep ? nil : pick
        }
        // Whatever belongs together has to be among those that are looked at. `isWhole` sees to the rest.
        let steps = Set(picks.filter { $0.isStep || $0.move.between != nil }.map(\.move.entityID))
        picks.removeAll { pick in pick.move.between.map { pick.changes || pick.isIdle || !steps.isSuperset(of: $0) } ?? false }
        let wanted = Set(picks.flatMap { ($0.move.between ?? []) + ($0.move.between == nil ? [] : [$0.move.entityID]) })
        picks = picks.filter { wanted.contains($0.move.entityID) } + picks.filter { !wanted.contains($0.move.entityID) && !$0.isIdle }
        func bits(_ ids: [Int]?) -> Int { picks.indices.reduce(0) { ids?.contains(picks[$1].move.entityID) == true ? $0 | 1 << $1 : $0 } }
        let sets = picks.indices.filter { picks[$0].move.between != nil }.map { i in
            (id: 1 << i, needs: bits(picks[i].move.between), count: picks[i].move.between!.count, halves: bits(picks[i].move.halves))
        }
        let idle = picks.indices.reduce(0) { picks[$1].isIdle ? $0 | 1 << $1 : $0 }
        let early = picks.indices.reduce(0) { picks[$1].isEarly ? $0 | 1 << $1 : $0 }
        // Halves join by themselves once everything between them is gone, so one can only be played before that.
        let splits = c.moves.compactMap { move -> (needs: Int, halves: Int)? in
            guard let between = move.between, bits(between).nonzeroBitCount == between.count else { return nil }
            return (bits(between), bits(move.halves))
        }
        /// Whether every card is whole by the time it is played. One that does nothing by itself has to be there for another.
        func isWhole(_ mask: Int) -> Bool {
            var reasons = 0
            for one in sets where mask & one.id != 0 {
                guard one.needs.nonzeroBitCount == one.count, mask & one.needs == one.needs, mask & one.halves == 0 else { return false }
                reasons |= one.needs
            }
            // Only one of them can be the first.
            return mask & idle & ~reasons == 0 && (reasons & early).nonzeroBitCount <= 1
        }
        /// Whether the order that the bonuses ask for leaves every card playable.
        func isInOrder(_ mask: Int, _ first: Int?, _ turning: [Int]) -> Bool {
            let reasons = sets.reduce(0) { mask & $1.id == 0 ? $0 : $0 | $1.needs }, starter = reasons & early
            if starter != 0, first.map({ 1 << $0 != starter }) ?? !turning.isEmpty { return false }
            // Something has to be left between the halves until they are played.
            var soon = (turning + [first].compactMap { $0 }).reduce(starter) { $0 | 1 << $1 }
            for one in sets where soon & one.id != 0 { soon |= one.needs } // what makes that one whole comes even earlier
            return splits.allSatisfy { mask & $0.halves == 0 || mask & $0.needs != $0.needs || $0.needs & ~soon != 0 }
        }
        let stirs = any(c.mine, stirring)
        let casts = any(c.mine, "你施放[^。]*后，随机施放")
        // Using one card may cost us another, or fill the board.
        let discards = any(c.mine, "(使用|施放)[^。]*，[^。]*弃|使用一张牌后变形") || c.mine.inPlay.contains("BE_EVENT_103e")
        let breeds = any(c.mine, "你(使用|施放)[^。]*，[^。]*召唤|Afterthisisplayed,summon")
        let isOnce = any(c.mine, once) || any(c.theirs, once)
        // Those that may cost us the game before we are done.
        let risky = frail && any(c.mine, trigger + "抽") || c.mine.health <= 10 && any(c.mine, trigger + "对你的英雄造成")
            || any(c.mine, "^(在本回合中)?消耗生命值") // the price of a card in hand
        // Theirs that could make up for damage, or get in the way.
        let guarded = risky || isOnce || isGuarded(c.theirs, any: any) || any(c.theirs, "(?<!为)你的?对手(使用|施放|召唤|攻击)")
            || any(c.mine, confusion) || any(c.theirs, confusion)
        let reacts = any(c.theirs, reactions + "|" + rattle) || any(c.mine, "亡语：[^。]*(每个|双方|所有)")
        // Whether clearing the way will go as planned.
        let quiet = !stirs && !any(c.mine, "亡语：[^。]*(每个|双方|所有)|使用[^。]*，将本随从移回|友方随从攻击时")
        let isClear = [false: quiet && isCalm(c.theirs, splash: false, plain: plain), true: quiet && isCalm(c.theirs, splash: true, plain: plain)]

        // Those who can attack the hero now, and those who could once no taunt is left.
        var open: [Int] = [], waiting: [Int] = [], fighters: [Siege.Tool] = []
        for attack in c.attacks! {
            let face = attack.hitsHero ? hit(attack, of: c.mine, plain: plain) : 0, all = Array(repeating: face, count: attack.times)
            if attack.waits { waiting += all } else { open += all }
            guard isBlocked, !attack.targets.isEmpty else { continue }
            var one = tool(attack, damage: attack.damage, face: face, of: c.mine, targets: attack.targets, plain: plain)
            if attack.isHero {
                // Enough has to be left that drawing a card and the like are no risk.
                if one.life > 0 { one.life = any(c.mine, "对你的英雄造成") ? 0 : c.mine.health - (frail ? 0 : 5) }
            }
            // That card may be the next one we need.
            if plain(attack.card.id).contains("弃") { continue }
            fighters.append(one)
        }

        /// The cards to play, and the spell among them that gets a bonus meant for one.
        struct Plan {
            let used: [Int]
            let first: Int?
            let turning: [Int] // these have to come next, before they turn into something else
            let isClear: Bool
            let total: Int // if no taunt were left and none of it were used on them
        }
        var best = 0, firm = 0, sure = 0, plans: [Plan] = []
        // The first spell gets the whole bonus. The next ones can only count on what stays.
        let lasting = stirs ? 0 : c.lastingSpellDamage, extra = c.spellDamage - lasting
        func bonus(_ i: Int, _ first: Int?) -> Int { picks[i].isSpell ? lasting + (i == first ? extra : 0) : 0 }
        // A hand holds ten cards, of which few deal damage.
        for mask in 0..<(1 << min(picks.count, 11)) where isWhole(mask) {
            let used = picks.indices.filter { $0 < 11 && mask & 1 << $0 != 0 }
            guard fits(used.map { picks[$0] }, isJoining: used.contains { picks[$0].move.between != nil }) else { continue }
            let spells = used.filter { picks[$0].isSpell }, splash = used.contains { picks[$0].splash }
            // One that has to be put together can't be the first if that takes another spell.
            let late = spells.filter { i in picks[i].move.between.map { ids in spells.contains { ids.contains(picks[$0].move.entityID) } } ?? false }
            let firsts: [Int?] = extra > 0 && !spells.isEmpty ? spells.filter { (spells.count == 1 || !picks[$0].isLast) && !late.contains($0) } : [nil]
            for first in firsts {
                let turning = spells.filter { $0 != first && picks[$0].changes && picks[$0].move.counter < spells.count }
                    .sorted { picks[$0].move.counter < picks[$1].move.counter }
                guard zip(turning, (first == nil ? 1 : 2)...).allSatisfy({ picks[$0].move.counter >= $1 }), isInOrder(mask, first, turning) else { continue }
                var total = open.reduce(0, +), top = open.max() ?? 0, later = 0
                for i in used {
                    let more = bonus(i, first)
                    for hit in picks[i].hits { (total, top) = (total + hit + more, max(top, hit + more)) }
                    if picks[i].face > 0 {
                        if isBlocked { later += picks[i].face } else { total += picks[i].face }
                        top = max(top, picks[i].face)
                    }
                }
                // A shield takes the biggest hit, along with the bonus that it had.
                let now = isOnce ? top : total - (c.theirs.shielded ? top : 0)
                best = max(best, now)
                firm = max(firm, now)
                if !guarded && !((stirs || splash) && reacts) { sure = max(sure, now) }
                guard isBlocked, !isOnce else { continue }
                later += waiting.reduce(0, +)
                // By the time of the last card, a minion with Spell Damage may be gone.
                let lost = lasting * used.filter { picks[$0].isLast && picks[$0].isSpell }.reduce(0) { $0 + picks[$1].hits.count }
                let all = total + later - lost - (c.theirs.shielded ? max(top, waiting.max() ?? 0) : 0)
                if later > lost { plans.append(Plan(used: used, first: first, turning: turning, isClear: isClear[splash]!, total: all)) }
            }
        }
        // The most promising ones first. Once the best is better than what the others could be, we are done.
        // Those that will go as planned come before the others, which only matter if they do better.
        plans.sort { $0.total > $1.total }
        for isClear in [true, false] {
            var steps = 20000
            for plan in plans where plan.isClear == isClear {
                let known = isClear ? firm : best
                guard plan.total > known, steps > 0 else { break }
                guard let cost = cost(of: plan, below: plan.total - known, steps: &steps) else { continue }
                best = max(best, plan.total - cost)
                guard isClear else { continue }
                firm = plan.total - cost
                if !guarded { sure = max(sure, firm) }
            }
        }
        /// What has to be used on taunts instead of the hero.
        func cost(of plan: Plan, below limit: Int, steps: inout Int) -> Int? {
            let sweep = plan.used.flatMap { i in picks[i].sweep.map { $0 + bonus(i, plan.first) } }
            var tools = fighters
            let before = Set(plan.used.flatMap { picks[$0].move.between ?? [] })
            for i in plan.used {
                if var tool = picks[i].tool {
                    let more = picks[i].toolBonus && !tool.destroys ? bonus(i, plan.first) : 0
                    (tool.damage, tool.bonus) = (tool.damage + more, more)
                    if tool.face > 0 { tool.face += more }
                    if picks[i].isSpell { tool.turn = i == plan.first ? 1 : plan.turning.firstIndex(of: i).map { $0 + 2 } ?? Siege.anyTurn }
                    if before.contains(picks[i].move.entityID), tool.turn == nil || tool.turn == Siege.anyTurn { tool.turn = Siege.before }
                    tools.append(tool)
                }
                if let strike = picks[i].strike, !strike.targets.isEmpty {
                    tools.append(tool(strike, damage: strike.damage, face: picks[i].face, of: c.mine, targets: strike.targets, plain: plain))
                }
            }
            // Breaking a shield before another card hits everyone takes both in that order.
            let breakFirst = before.isEmpty && (plan.turning + [plan.first].compactMap { $0 }).allSatisfy { picks[$0].sweep.isEmpty }
            guard let walls = walls(c.theirs, after: sweep, breakFirst: breakFirst, plain: plain) else { return nil }
            return Siege.cost(walls, tools, below: limit, steps: &steps)
        }
        func line(_ damage: Int, _ note: Note) -> Line { Line(damage: damage, health: c.theirs.health, note: note) }
        guard best >= c.theirs.health else { return line(firm, .short(c.theirs.health - firm)) }
        guard c.isSettled else { return line(best, .none) }
        if c.theirs.secrets > 0 { return line(best, .secret) }
        return sure >= c.theirs.health ? line(firm, .enough) : line(best, .unsure)

        /// Whether all of these can be played in one turn.
        func fits(_ used: [Pick], isJoining: Bool) -> Bool {
            let cards = used.map(\.move)
            // A lower price may only be for the next card, so just one of them gets it.
            let full = cards.map { max($0.cost, $0.kind == "HERO_POWER" ? 0 : $0.card.cost) }
            let saved = zip(full, cards).map { $0 - $1.cost }.max() ?? 0
            guard full.reduce(0, +) - saved <= c.mana, cards.filter({ $0.kind == "MINION" }).count <= c.room else { return false }
            let hand = used.filter { $0.move.kind != "HERO_POWER" }
            if casts || discards, hand.count > 1 { return false }
            // On the way to another card, everything that needs a place has to get one. A spell that summons needs one as well.
            if isJoining {
                let places = cards.filter { $0.kind == "MINION" }.count + used.reduce(0) { $0 + $1.summons }
                if places > 0, breeds || places > c.room { return false }
            }
            // Minions go first, unless something has to happen before that. Whatever gets summoned by then takes a place.
            for one in used where one.move.kind == "MINION" && (isBlocked || one.isLast || one.summons > 0) {
                let others = used.filter { $0.move.entityID != one.move.entityID }
                if breeds && !others.isEmpty { return false }
                if cards.filter({ $0.kind == "MINION" }).count + others.reduce(0, { $0 + $1.summons }) > c.room { return false }
            }
            // The hero power goes first, and at most one card that could spoil others goes last.
            guard hand.filter(\.isLast).count <= 1 else { return false }
            return true
        }
    }
}
