import Foundation

/// swiftc -swift-version 5 -O Sources/{Models,Catalog,CardDetails,Engine,LogFeed,Stats,Storage,Related,Purpose,Secrets}.swift Tests/SecretCheck.swift -o /tmp/SecretCheck
/// /tmp/SecretCheck [Logs folder]
/// Checks what the opponent's secrets can still be after everything we do. Logs are only read.
@main
enum SecretCheck {
    static var catalog: Catalog!
    static var related: Related!

    static func check(_ ok: Bool, _ message: @autoclosure () -> String, line: UInt = #line) {
        if ok { return }
        print("Failed:", message(), "line", line)
        exit(1)
    }

    static func main() throws {
        catalog = try Catalog(url: URL(fileURLWithPath: "Resources/cards.tsv"))
        related = Related(catalog: catalog, details: CardDetails(url: URL(fileURLWithPath: "Resources/details.json")))
        rules()
        cues()
        pairs()
        rare()
        if let path = CommandLine.arguments.dropFirst().first { try logs(URL(fileURLWithPath: path)) }
    }

    // MARK: Card texts

    /// Every secret in Standard, read by hand. New cards make this fail first.
    static func rules() {
        let known: [String: [String: (SecretCue, room: Bool, prey: Bool)]] = [
            "MAGE": [
                "爆炸符文": (.minion, false, false), "法术反制": (.spell, false, false), "寒冰护体": (.attackedHero, false, false),
                "绿洲盟军": (.attackedMinion, true, false), "秘法误导": (.minionAttacked, false, false), "无穷烈焰": (.turnEnd, false, true)
            ],
            "HUNTER": [
                "爆炸陷阱": (.attackedHero, false, false), "冰冻陷阱": (.minionAttacked, false, false), "捕鼠陷阱": (.thirdCard, true, false),
                "失时往生": (.lateDeath, true, false), "压感陷阱": (.spell, false, true)
            ]
        ]
        for (heroClass, _) in HeroClass.all {
            let cards = related.secrets(of: heroClass), expected = known[heroClass] ?? [:]
            check(Set(cards.map(\.card.name)) == Set(expected.keys) && cards.count == expected.count, "Secrets of \(heroClass): \(cards.map(\.card.name))")
            for (card, text) in cards {
                let rule = SecretRule(text), want = expected[card.name]!
                check(rule.cue == want.0 && rule.needsRoom == want.room && rule.needsPrey == want.prey && rule.isSure, "\(card.name): \(rule)")
            }
        }
        // Unknown wording stays on the list whatever happens.
        let everything = Set(SecretCue.allCases.map { QuietCue(cue: $0, room: true, prey: true) })
        for text in ["奥秘：当你的对手使用一张任务牌后，抽一张牌。", "奥秘：当你的对手施放一个法术后，如果你的手牌中有龙牌，造成3点伤害。", "", "奥秘"] {
            check(!SecretRule(text).isRuledOut(by: everything), "Ruled out without knowing how: \(text)")
        }
        check(SecretRule("随便什么").hint == "条件见卡面", "Hint for unknown wording")
        print("Texts of", known.values.map(\.count).reduce(0, +), "secrets passed")
    }

    // MARK: Made-up turns

    /// A game in which we are player 1.
    final class Table {
        let engine = Engine(catalog: SecretCheck.catalog, deck: nil)
        private var next = 100, turns = 0

        init(_ foe: String) {
            let heroes = [(1, "SHAMAN"), (2, foe)]
            for (side, _) in heroes {
                feed("Player EntityID=\(side + 1) PlayerID=\(side)")
                feed("    tag=HERO_ENTITY value=\(side + 9)")
            }
            for (side, name) in [(1, "Someone#1"), (2, "UNKNOWN HUMAN PLAYER")] {
                engine.consume("GameState.DebugPrintGame() - PlayerID=\(side), PlayerName=\(name)")
            }
            for (side, heroClass) in heroes {
                make(id: side + 9, side, "PLAY", "HERO", ["tag=CLASS value=\(heroClass)"])
            }
            feed("TAG_CHANGE Entity=GameEntity tag=STATE value=RUNNING")
        }

        func feed(_ body: String) { engine.consume("GameState.DebugPrintPower() - " + body) }

        @discardableResult
        func make(id: Int? = nil, _ side: Int, _ zone: String, _ kind: String, _ more: [String] = [], card: String = "X") -> Int {
            let id = id ?? next
            next = max(next, id) + 1
            feed("FULL_ENTITY - Creating ID=\(id) CardID=\(card)")
            for tag in ["tag=CONTROLLER value=\(side)", "tag=CARDTYPE value=\(kind)", "tag=ZONE value=\(zone)"] + more { feed("    " + tag) }
            return id
        }
        func minions(_ side: Int, _ n: Int) -> [Int] { (0..<n).map { _ in make(side, "PLAY", "MINION") } }
        /// A secret that some effect put there.
        func secret(_ heroClass: String = "MAGE") -> Int { make(2, "SECRET", "SPELL", ["tag=SECRET value=1", "tag=CLASS value=\(heroClass)"], card: "") }

        func tag(_ id: Int, _ name: String, _ value: String) { feed("TAG_CHANGE Entity=[entityName=x id=\(id) zone=x zonePos=0 cardId= player=1] tag=\(name) value=\(value) ") }
        func move(_ id: Int, _ zone: String) { tag(id, "ZONE", zone) }

        func turn(_ side: Int) {
            turns += turns == 0 ? side : 1
            feed("TAG_CHANGE Entity=\(side == 1 ? "Someone#1" : "Other#2") tag=CURRENT_PLAYER value=1 ")
            feed("TAG_CHANGE Entity=Someone#1 tag=NUM_CARDS_PLAYED_THIS_TURN value=0 ")
            feed("TAG_CHANGE Entity=GameEntity tag=TURN value=\(turns) ")
            for step in ["MAIN_READY", "MAIN_ACTION"] { feed("TAG_CHANGE Entity=GameEntity tag=STEP value=\(step) ") }
        }
        func end(_ inside: () -> Void = {}) {
            feed("TAG_CHANGE Entity=GameEntity tag=STEP value=MAIN_END ")
            inside()
            feed("TAG_CHANGE Entity=GameEntity tag=STEP value=MAIN_CLEANUP ")
        }

        /// Our card from the hand. It is on the board or in the graveyard before anything can answer.
        @discardableResult
        func play(_ kind: String, _ number: Int = 1, _ inside: (Int) -> Void = { _ in }) -> Int {
            let id = make(1, "HAND", kind)
            feed("BLOCK_START BlockType=PLAY Entity=[entityName=x id=\(id) zone=HAND zonePos=1 cardId=X player=1] EffectCardId=System.Collections.Generic.List`1[System.String] EffectIndex=0 Target=0 SubOption=-1 ")
            feed("    TAG_CHANGE Entity=Someone#1 tag=NUM_CARDS_PLAYED_THIS_TURN value=\(number) ")
            move(id, "PLAY")
            inside(id)
            if kind == "SPELL" { move(id, "GRAVEYARD") }
            feed("BLOCK_END")
            return id
        }
        func attack(_ by: Int, _ on: Int, _ inside: () -> Void = {}) {
            func name(_ id: Int, _ side: Int) -> String { "[entityName=x id=\(id) zone=PLAY zonePos=0 cardId=X player=\(side)]" }
            feed("BLOCK_START BlockType=ATTACK Entity=\(name(by, 1)) EffectCardId=System.Collections.Generic.List`1[System.String] EffectIndex=0 Target=\(name(on, 2)) SubOption=-1 ")
            inside()
            feed("BLOCK_END")
        }
        /// It goes off, inside whatever is happening.
        func reveal(_ id: Int, _ name: String) {
            let card = ["MAGE", "HUNTER"].flatMap { SecretCheck.related.secrets(of: $0) }.first { $0.card.name == name }!.card
            feed("    BLOCK_START BlockType=TRIGGER Entity=[entityName=x id=\(id) zone=SECRET zonePos=0 cardId= player=2] EffectCardId=x EffectIndex=0 Target=0 SubOption=-1 TriggerKeyword=SECRET")
            feed("        SHOW_ENTITY - Updating Entity=[entityName=x id=\(id) zone=SECRET zonePos=0 cardId= player=2] CardID=\(card.id)")
            feed("            tag=ZONE value=SECRET")
            feed("    BLOCK_END")
            move(id, "GRAVEYARD")
        }

        var guess: SecretGuess? { SecretGuess(engine.snapshot().secrets, pool: SecretCheck.related.secrets) }
        /// What is off the list.
        func gone(_ heroClass: String = "MAGE") -> Set<String> {
            Set(SecretCheck.related.secrets(of: heroClass).map(\.card.name)).subtracting(guess!.rows.map(\.card.name))
        }
    }

    static let myHero = 10, theirHero = 11

    static func cues() {
        /// Our turn, with one secret up.
        func one(_ expected: Set<String>, of heroClass: String = "MAGE", line: UInt = #line, _ act: (Table) -> Void) {
            let table = Table(heroClass)
            table.turn(2)
            _ = table.secret(heroClass)
            table.end()
            table.turn(1)
            check(table.gone(heroClass).isEmpty && table.guess?.count == 1 && table.guess?.ruledOut == 0, "Ruled out before we did anything", line: line)
            let before = table.guess!.all.map(\.card)
            act(table)
            check(table.gone(heroClass) == expected, "\(table.gone(heroClass)) instead of \(expected)", line: line)
            check(table.guess?.ruledOut == expected.count, "Count of what is ruled out", line: line)
            check(Set(table.guess!.all.filter(\.isOut).map(\.card.name)) == expected && table.guess!.all.map(\.card) == before, "In grey, and in its place", line: line)
        }

        // Cards we play
        one(["爆炸符文"]) { $0.play("MINION") }
        one([]) { t in t.play("MINION") { t.move($0, "GRAVEYARD") } } // nothing left to hit
        one([]) { t in t.play("MINION") { t.tag($0, "DORMANT", "1") } }
        one(["法术反制"]) { $0.play("SPELL") }
        one([]) { $0.play("WEAPON") }
        one([]) { $0.play("LOCATION") }
        one([], of: "HUNTER") { $0.play("SPELL") } // no minion for 压感陷阱 to kill
        one(["压感陷阱"], of: "HUNTER") { t in _ = t.minions(1, 1); t.play("SPELL") }
        one([], of: "HUNTER") { t in
            // The spell itself brought the only minion. The trap may have come too early for it.
            t.play("SPELL") { _ in _ = t.minions(1, 1) }
        }
        one([], of: "HUNTER") { t in t.play("WEAPON", 1); t.play("WEAPON", 2) }
        one(["捕鼠陷阱"], of: "HUNTER") { t in for n in 1...3 { t.play("WEAPON", n) } }
        one([], of: "HUNTER") { t in _ = t.minions(2, 7); for n in 1...3 { t.play("WEAPON", n) } } // no room for the rat

        // Attacks
        one(["寒冰护体"]) { $0.attack(myHero, theirHero) }
        one(["寒冰护体", "秘法误导"]) { t in t.attack(t.minions(1, 1)[0], theirHero) }
        one(["绿洲盟军"]) { t in t.attack(myHero, t.minions(2, 1)[0]) }
        one(["绿洲盟军", "秘法误导"]) { t in t.attack(t.minions(1, 1)[0], t.minions(2, 6)[0]) }
        one(["秘法误导"]) { t in t.attack(t.minions(1, 1)[0], t.minions(2, 7)[0]) } // no room for the elemental
        one(["爆炸陷阱"], of: "HUNTER") { $0.attack(myHero, theirHero) }
        one(["爆炸陷阱", "冰冻陷阱"], of: "HUNTER") { t in t.attack(t.minions(1, 1)[0], theirHero) }
        one(["冰冻陷阱"], of: "HUNTER") { t in t.attack(t.minions(1, 1)[0], t.minions(2, 1)[0]) }

        // The end of our turn
        one([]) { $0.end() }
        one(["无穷烈焰"]) { t in _ = t.minions(1, 1); t.end() }
        one([]) { t in
            let m = t.minions(1, 1)[0]
            t.tag(m, "DORMANT", "1") // can't be hit
            t.end()
        }

        // A minion that dies in the turn after it was played
        func lives(_ expected: Set<String>, played round: Int, room: Bool = true, line: UInt = #line) {
            let t = Table("HUNTER")
            t.turn(2)
            _ = t.secret("HUNTER")
            func arrive() -> Int {
                let id = t.make(2, "HAND", "MINION")
                t.feed("BLOCK_START BlockType=PLAY Entity=[entityName=x id=\(id) zone=HAND zonePos=1 cardId=X player=2] EffectCardId=x EffectIndex=0 Target=0 SubOption=-1 ")
                t.move(id, "PLAY")
                t.feed("BLOCK_END")
                return id
            }
            let id = arrive()
            if !room { _ = t.minions(2, 7) }
            t.end()
            for _ in 0..<round { t.turn(1); t.end(); t.turn(2); t.end() }
            t.turn(1)
            t.feed("BLOCK_START BlockType=DEATHS Entity=GameEntity EffectCardId=x EffectIndex=0 Target=0 SubOption=-1 ")
            t.move(id, "GRAVEYARD")
            t.feed("BLOCK_END")
            t.play("WEAPON") // whatever comes next settles it
            check(t.gone("HUNTER") == expected, "Death: \(t.gone("HUNTER"))", line: line)
        }
        lives(["失时往生"], played: 0)
        lives([], played: 1)
        lives([], played: 0, room: false)

        // Nothing we did before it was there counts, and nothing in the opponent's own turn does.
        let t = Table("MAGE")
        t.turn(1)
        t.play("SPELL"); t.play("MINION")
        t.end()
        t.turn(2)
        _ = t.secret()
        t.attack(theirHero, myHero)
        t.end()
        check(t.gone().isEmpty, "Ruled out in the opponent's turn: \(t.gone())")
        // Some effect can put one there while we play. It wasn't there to see it.
        t.turn(1)
        t.play("SPELL") { _ in _ = t.secret() }
        check(t.guess?.count == 2 && t.gone().isEmpty, "A new secret can still be anything: \(t.gone())")
        t.play("SPELL")
        check(t.gone() == ["法术反制"], "Now neither is \(t.gone())")
        // Quests share the zone. They aren't secrets.
        let quest = Table("MAGE")
        quest.turn(2)
        quest.make(2, "SECRET", "SPELL", ["tag=QUEST value=1"], card: "UNG_028")
        check(quest.guess == nil, "A quest counts as a secret")
        quest.end()
        quest.turn(1)
        quest.play("SPELL")
        check(quest.engine.snapshot().secrets == nil, "A quest was watched")
        print("Made-up turns passed")
    }

    static func pairs() {
        let t = Table("MAGE")
        t.turn(2)
        let first = t.secret(), second = t.secret()
        t.end()
        t.turn(1)
        // While one goes off, the other's silence proves nothing. It isn't the same card, though.
        t.play("SPELL") { _ in t.reveal(first, "法术反制") }
        check(t.guess?.count == 1 && t.gone() == ["法术反制"], "After one of two: \(t.gone())")
        let m = t.minions(1, 1)[0]
        t.attack(m, theirHero) { t.reveal(second, "秘法误导") }
        check(t.guess == nil, "Nothing is left")
        t.end()
        // The same card can come back later.
        t.turn(2)
        _ = t.secret()
        check(t.gone().isEmpty, "A new secret starts afresh: \(t.gone())")

        // 冰冻陷阱 sends the attacker home, so 爆炸陷阱 never had its chance.
        let traps = Table("HUNTER")
        traps.turn(2)
        let ice = traps.secret("HUNTER")
        _ = traps.secret("HUNTER")
        traps.end()
        traps.turn(1)
        traps.attack(traps.minions(1, 1)[0], theirHero) { traps.reveal(ice, "冰冻陷阱") }
        check(traps.guess?.count == 1 && traps.gone("HUNTER") == ["冰冻陷阱"], "After an attack that was called off: \(traps.gone("HUNTER"))")
        traps.attack(myHero, theirHero)
        check(traps.gone("HUNTER") == ["冰冻陷阱", "爆炸陷阱"], "After an attack that went through: \(traps.gone("HUNTER"))")

        // A secret from the hand comes without details until it goes off, and then its play has a name.
        let played = Table("MAGE")
        played.turn(2)
        let id = played.make(2, "HAND", "", card: "")
        played.feed("BLOCK_START BlockType=PLAY Entity=[entityName=UNKNOWN ENTITY [cardType=INVALID] id=\(id) zone=HAND zonePos=1 cardId= player=2] EffectCardId=x EffectIndex=0 Target=0 SubOption=-1 ")
        played.move(id, "SECRET")
        played.feed("BLOCK_END")
        played.end()
        played.turn(1)
        check(played.guess?.count == 1 && played.guess?.rows.count == 6 && played.engine.snapshot().plays.isEmpty, "A secret from the hand")
        played.play("MINION") { _ in played.reveal(id, "爆炸符文") }
        check(played.guess == nil && played.engine.snapshot().plays.map(\.card.name) == ["爆炸符文"] && played.engine.snapshot().plays[0].turn == 1, "Its play has a name now")

        // Going back in time covers it again, but we know it now. The other one can't be the same.
        let back = Table("MAGE")
        back.turn(2)
        let seen = back.secret(), other = back.secret()
        back.end()
        back.turn(1)
        let mine = back.play("MINION") { _ in back.reveal(seen, "爆炸符文") }
        back.feed("BLOCK_START BlockType=GAME_RESET Entity=[entityName=x id=\(mine) zone=PLAY zonePos=1 cardId=X player=1] EffectCardId=x EffectIndex=0 Target=0 SubOption=-1 ")
        back.feed("    RESET_GAME")
        for (id, side, zone) in [(myHero, 1, "PLAY"), (theirHero, 2, "PLAY"), (mine, 1, "HAND"), (seen, 2, "SECRET"), (other, 2, "SECRET")] {
            back.feed("    FULL_ENTITY - Updating [entityName=x id=\(id) zone=\(zone) zonePos=0 cardId= player=\(side)] CardID=")
            back.feed("        tag=ZONE value=\(zone)")
        }
        back.feed("BLOCK_END")
        let secrets = back.engine.snapshot().secrets!
        check(secrets.map { $0.card?.name } == ["爆炸符文", nil], "After a rewind: \(secrets)")
        check(back.guess?.count == 2 && back.guess?.rows.count == 6, "One is known, the other is one of five")
        back.play("SPELL")
        check(back.gone() == ["法术反制"], "The known one stays on the list: \(back.gone())")
        print("Several secrets passed")
    }

    /// Guesses made directly, for what is hard to act out.
    static func rare() {
        let pool = related.secrets
        func rows(_ secrets: [HiddenSecret]) -> [String] { SecretGuess(secrets, pool: pool)!.rows.map(\.card.name) }
        check(SecretGuess(nil, pool: pool) == nil && SecretGuess([], pool: pool) == nil, "No secrets, no list")
        let mage = pool("MAGE"), all = Set(mage.map(\.card.id))
        func only(_ names: String...) -> HiddenSecret {
            HiddenSecret(entityID: 1, heroClass: "MAGE", others: all.subtracting(mage.filter { names.contains($0.card.name) }.map(\.card.id)))
        }
        // If one can only be 法术反制, the other is something else.
        check(rows([only("法术反制"), only("法术反制", "寒冰护体")]) == ["法术反制", "寒冰护体"], "Two secrets, two cards")
        check(rows([only("法术反制", "寒冰护体"), only("法术反制", "寒冰护体"), only("法术反制", "寒冰护体", "绿洲盟军")]) == ["法术反制", "寒冰护体", "绿洲盟军"], "Three secrets")
        let summary = SecretGuess([only("法术反制"), only("法术反制", "寒冰护体", "绿洲盟军")], pool: pool)!
        check(summary.rows.count == 3 && summary.ruledOut == 3 && summary.summary == "3 种可能 · 已排除 3", "Summary: \(summary.summary)")
        // Without enough space, what is ruled out goes first.
        check(summary.all.count == 6 && summary.lines(9) == summary.all && summary.lines(3) == summary.rows && summary.lines(2) == Array(summary.rows.prefix(2)), "Lines")
        let four = summary.lines(4)
        check(four.filter { !$0.isOut } == summary.rows && four.filter(\.isOut) == [summary.all.first(where: \.isOut)!] && four == summary.all.filter(four.contains), "Lines in their order")
        // Stolen from another class, or from outside Standard.
        let mixed = SecretGuess([HiddenSecret(entityID: 1, heroClass: "HUNTER"), HiddenSecret(entityID: 2, heroClass: "MAGE")], pool: pool)!
        check(mixed.rows.count == 11 && mixed.ruledOut == 0 && mixed.count == 2, "Secrets of two classes")
        let none = SecretGuess([HiddenSecret(entityID: 1, heroClass: "PALADIN")], pool: pool)!
        check(none.rows.isEmpty && none.count == 1 && none.summary == "不在标准奥秘中", "A class without secrets in Standard")
        let wild = SecretGuess([only(), HiddenSecret(entityID: 2, heroClass: "MAGE")], pool: pool)!
        check(wild.rows.count == 6, "One that fits nothing doesn't empty the list")
        check(SecretGuess([HiddenSecret(entityID: 1, heroClass: "MAGE")], pool: pool)!.rows.map(\.hint).allSatisfy { $0.hasPrefix("你") }, "Hints are about us")
        // What was stored before can still be read, and what is new survives.
        var snapshot = MatchSnapshot()
        snapshot.secrets = [HiddenSecret(entityID: 7, heroClass: "MAGE", quiet: [QuietCue(cue: .spell, room: true, prey: false)], others: ["A"])]
        let copy = try! JSONDecoder().decode(MatchSnapshot.self, from: JSONEncoder().encode(snapshot))
        check(copy.secrets == snapshot.secrets && copy.clock == nil, "Stored secrets")
        print("Rare cases passed")
    }

    // MARK: Real games

    static func logs(_ folder: URL) throws {
        var games = 0, shown = 0, wrong = 0, story: [String] = []
        for dir in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where dir.lastPathComponent.hasPrefix("Hearthstone_") {
            var engine: Engine?, last: SecretGuess?, before: [HiddenSecret] = [], begun = Date()
            try LogFeed(directory: dir).poll { event in
                switch event {
                case .reset: engine = nil
                case .start(let time, _):
                    games += 1
                    engine = Engine(catalog: catalog, deck: nil)
                    (last, before, begun) = (nil, [], time)
                case .line(let line):
                    guard let engine else { return }
                    // The answer is in the line that turns a secret over. Our list has to hold it.
                    if !before.isEmpty, line.contains("GameState."), line.contains("SHOW_ENTITY"),
                       let secret = before.first(where: { $0.card == nil && line.contains(" id=\($0.entityID) zone=SECRET") }),
                       let id = line.components(separatedBy: "CardID=").last?.trimmingCharacters(in: .whitespacesAndNewlines) {
                        shown += 1
                        let card = catalog.card(id: id)
                        if last?.rows.contains(where: { $0.card.name == card?.name }) != true {
                            wrong += 1
                            print("Not on the list:", id, card?.name ?? "-", "secret of", secret.heroClass)
                        }
                    }
                    engine.consume(line)
                    // Changes only happen on these lines, and a snapshot takes time.
                    guard line.contains("GameState."), line.contains("SECRET") || line.contains("BLOCK_END") || line.contains("tag=STEP") || line.contains("SHOW_ENTITY"),
                          line.contains("SECRET") || !before.isEmpty else { return }
                    let snapshot = engine.snapshot()
                    before = snapshot.secrets ?? []
                    let guess = SecretGuess(snapshot.secrets, pool: related.secrets)
                    if guess != last {
                        last = guess
                        let time = begun.formatted(.dateTime.month().day().hour().minute())
                        story.append("\(time) T\(snapshot.turn) \(guess.map { "\($0.count) up: " + $0.rows.map(\.card.name).joined(separator: " ") } ?? "none")")
                    }
                }
            }
        }
        for line in story { print(" ", line) }
        check(wrong == 0, "\(wrong) secrets weren't on the list")
        print("Local logs:", games, "games,", shown, "secrets turned over, all on the list")
    }
}
