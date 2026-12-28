import Foundation

// Build with Sources/{Models,Catalog,Engine,LogFeed}.swift.
// Pass a Logs folder to additionally replay local sessions without persisting them.
@main
struct EngineCheck {
    static func main() throws {
        let catalog = try Catalog(url: URL(fileURLWithPath: "Resources/cards.tsv"))
        let card = catalog.card(id: "CORE_GIL_836")!
        let deck = Deck(name: "test", code: "", cards: [card: 2])
        let engine = Engine(catalog: catalog, deck: deck)
        func feed(_ body: String) { engine.consume("GameState.DebugPrintPower() - " + body) }
        func count(_ n: Int) {
            let s = engine.snapshot()
            precondition(s.myDeckCount == n && s.remaining[card, default: 0] == n && s.warning == nil)
        }
        for (id, player) in [(2, 1), (3, 2)] { feed("Player EntityID=\(id) PlayerID=\(player)") }
        for id in 4...6 {
            feed("FULL_ENTITY - Creating ID=\(id) CardID=")
            feed("    tag=ZONE value=DECK")
            feed("    tag=CONTROLLER value=\(id == 6 ? 2 : 1)")
        }
        feed("TAG_CHANGE Entity=GameEntity tag=STATE value=RUNNING")
        feed("SHOW_ENTITY - Updating Entity=4 CardID=\(card.id)")
        feed("    tag=ZONE value=HAND")
        count(1)
        precondition(engine.snapshot().trackedDraws == [] && engine.snapshot().opening == nil)
        feed("TAG_CHANGE Entity=4 tag=ZONE value=DECK")
        count(2)
        feed("TAG_CHANGE Entity=4 tag=ZONE value=HAND")
        feed("FULL_ENTITY - Creating ID=9 CardID=DINO_COIN2")
        feed("    tag=CONTROLLER value=1")
        feed("    tag=ZONE value=HAND")
        feed("TAG_CHANGE Entity=GameEntity tag=NEXT_STEP value=MAIN_READY")
        feed("TAG_CHANGE Entity=GameEntity tag=STEP value=MAIN_READY")
        precondition(engine.snapshot().opening == [card] && engine.snapshot().draws.isEmpty)
        // Our hand is listed from left to right.
        func hand() -> [String] {
            let s = engine.snapshot()
            precondition(s.hand!.count == s.myHandCount)
            return s.hand!.map(\.id)
        }
        precondition(hand() == [card.id, "DINO_COIN2"])
        feed("TAG_CHANGE Entity=4 tag=ZONE_POSITION value=2")
        feed("TAG_CHANGE Entity=9 tag=ZONE_POSITION value=1")
        precondition(hand() == ["DINO_COIN2", card.id])
        feed("TAG_CHANGE Entity=4 tag=ZONE value=PLAY")
        precondition(hand() == ["DINO_COIN2"])
        feed("TAG_CHANGE Entity=4 tag=ZONE value=GRAVEYARD")
        count(1)
        feed("FULL_ENTITY - Creating ID=7 CardID=\(card.id)")
        feed("    tag=CONTROLLER value=1")
        feed("    tag=ZONE value=HAND")
        count(1)
        feed("TAG_CHANGE Entity=7 tag=ZONE value=DECK")
        count(2)
        feed("TAG_CHANGE Entity=7 tag=ZONE value=GRAVEYARD")
        count(1)
        precondition(engine.snapshot().draws.isEmpty)
        let other = catalog.card(id: "CORE_EX1_246")!
        feed("CHANGE_ENTITY - Updating Entity=4 CardID=\(other.id)")
        feed("TAG_CHANGE Entity=4 tag=ZONE value=DECK")
        precondition(engine.snapshot().remaining == [card: 1, other: 1])
        feed("TAG_CHANGE Entity=4 tag=ZONE value=HAND")
        count(1)
        let first = Draw(card: other, turn: 1, entityID: 4)
        precondition(engine.snapshot().draws == [first] && engine.snapshot().opening == [card])
        feed("TAG_CHANGE Entity=GameEntity tag=TURN value=6")
        feed("TAG_CHANGE Entity=6 tag=ZONE value=HAND")
        // Client's printed descriptor can lag behind the actual HAND tag.
        feed("BLOCK_START BlockType=PLAY Entity=[entityName=UNKNOWN ENTITY [cardType=INVALID] id=6 zone=DECK zonePos=0 cardId= player=2] EffectCardId=")
        precondition(engine.snapshot().plays.isEmpty)
        feed("SHOW_ENTITY - Updating Entity=6 CardID=\(card.id)")
        feed("    tag=ZONE value=PLAY")
        feed("BLOCK_START BlockType=PLAY Entity=6 EffectCardId=")
        precondition(engine.snapshot().plays == [SeenPlay(card: card, turn: 3)])
        // Generated in hand, and one of our own cards taken by the opponent.
        feed("FULL_ENTITY - Creating ID=20 CardID=")
        feed("    tag=CONTROLLER value=2")
        feed("    tag=ZONE value=HAND")
        feed("BLOCK_START BlockType=PLAY Entity=20 EffectCardId=")
        feed("SHOW_ENTITY - Updating Entity=20 CardID=\(card.id)")
        feed("    tag=ZONE value=PLAY")
        precondition(engine.snapshot().plays == [SeenPlay(card: card, turn: 3), SeenPlay(card: card, turn: 3, created: true)])
        // Replaying/activating a permanent and returning it directly to hand
        // must not produce another draw. Shuffling it back and drawing it does.
        feed("TAG_CHANGE Entity=4 tag=ZONE value=PLAY")
        feed("BLOCK_START BlockType=PLAY Entity=4 EffectCardId=")
        feed("TAG_CHANGE Entity=4 tag=ZONE value=HAND")
        precondition(engine.snapshot().draws == [first])
        feed("TAG_CHANGE Entity=4 tag=ZONE value=DECK")
        feed("SHOW_ENTITY - Updating Entity=4 CardID=\(other.id)")
        feed("    tag=ZONE value=HAND")
        feed("TAG_CHANGE Entity=4 tag=ZONE value=HAND")
        feed("TAG_CHANGE Entity=5 tag=ZONE value=HAND")
        feed("SHOW_ENTITY - Updating Entity=5 CardID=\(card.id)")
        feed("    tag=ZONE value=HAND")
        feed("CHANGE_ENTITY - Updating Entity=5 CardID=\(other.id)")
        feed("    tag=ZONE value=HAND")
        // A change of controller during a theft isn't a draw from our deck.
        feed("TAG_CHANGE Entity=6 tag=ZONE value=DECK")
        feed("TAG_CHANGE Entity=6 tag=CONTROLLER value=1")
        feed("TAG_CHANGE Entity=6 tag=ZONE value=HAND")
        precondition(engine.snapshot().draws == [
            first, Draw(card: other, turn: 3, entityID: 4), Draw(card: card, turn: 3, entityID: 5)
        ])
        // Our own plays are kept apart from the opponent's.
        let before = engine.snapshot().plays
        feed("BLOCK_START BlockType=PLAY Entity=5 EffectCardId=")
        feed("TAG_CHANGE Entity=5 tag=ZONE value=PLAY")
        feed("BLOCK_START BlockType=PLAY Entity=5 EffectCardId=")
        precondition(engine.snapshot().ownPlays == [SeenPlay(card: other, turn: 3)] && engine.snapshot().plays == before)
        // A transformed card, a stolen one that has no position yet, and none of the opponent's.
        feed("FULL_ENTITY - Creating ID=21 CardID=")
        feed("    tag=CONTROLLER value=2")
        feed("    tag=ZONE value=HAND")
        precondition(hand() == ["DINO_COIN2", other.id, card.id] && engine.snapshot().theirHandCount == 1)
        feed("TAG_CHANGE Entity=2 tag=PLAYSTATE value=WON")
        feed("TAG_CHANGE Entity=GameEntity tag=STATE value=COMPLETE")
        precondition(engine.snapshot().outcome == .won)
        print("Synthetic checks passed")
        surrender(catalog)
        unlistedCards(catalog)
        opening(catalog)
        turnClock(catalog)
        rewind(catalog)
        guard let path = CommandLine.arguments.dropFirst().first else { return }
        let start = Date()
        let dirs = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil)
        var games = 0, ended = 0, incomplete = 0, plays = 0, draws = 0, created = 0, compared = 0, own = 0
        var turns = 0, untimed = 0, overrun: [Double] = []
        for dir in dirs.sorted(by: { $0.path < $1.path }) where dir.lastPathComponent.hasPrefix("Hearthstone_") {
            var current: Engine?, partial: Engine?, hidden = Set<Card>(), classes = Set<String>()
            func close() {
                guard let s = current?.snapshot() else { return }
                if s.outcome == .incomplete { incomplete += 1 }
                else if s.outcome != .playing { ended += 1 }
                plays += s.plays.count
                draws += s.draws.count
                own += s.ownPlays!.count
                precondition(s.ownClass == nil || classes.isEmpty || classes.contains(s.ownClass!), "Unexpected class")
                precondition(s.hand!.count == s.myHandCount, "Unknown card in our hand")
                created += s.plays.filter { $0.created == true }.count
                if let p = partial?.snapshot() {
                    // Without the newest cards of this deck, the counts must still agree.
                    let shown = s.remaining.filter { !hidden.contains($0.key) }
                    let lost = s.remaining.filter { hidden.contains($0.key) }.values.reduce(0, +)
                    precondition(p.remaining.filter { $0.key != .unlisted } == shown, "Known cards changed")
                    precondition(p.remaining[.unlisted, default: 0] + p.unknown == lost + s.unknown, "Unlisted cards miscounted")
                    precondition(p.warning == s.warning && p.draws.count == s.draws.count && p.plays.count == s.plays.count)
                    compared += 1
                }
                let known = s.remaining.values.reduce(0, +)
                print(games, s.outcome.rawValue, s.opponentClass, "turn", s.turn, "hand", s.myHandCount, "deck", s.myDeckCount, "list", known, "plays", s.plays.count, s.warning ?? "")
                print("Opening", s.opening?.map(\.name).joined(separator: ", ") ?? "—")
                print("Draws", s.draws.count, s.draws.map { "T\($0.turn) \($0.card.name)" }.joined(separator: ", "))
                if s.warning == nil { precondition(known + s.unknown == s.myDeckCount) }
            }
            try LogFeed(directory: dir).poll { event in
                switch event {
                case .reset: current = nil
                case .start(_, let queued):
                    close()
                    games += 1
                    let cards = queued.flatMap { try? catalog.decode($0.code) }
                    current = Engine(catalog: catalog, deck: cards)
                    partial = nil
                    classes = Set(cards?.cards.keys.map(\.cardClass) ?? []).subtracting(["NEUTRAL"])
                    if let queued, let cards {
                        hidden = Set(cards.cards.keys.sorted { $0.dbfId > $1.dbfId }.prefix(4))
                        let older = try! reduced(without: Set(hidden.map(\.id)))
                        let deck = try! older.decode(queued.code)
                        precondition(deck.unlisted == hidden.reduce(0) { $0 + cards.cards[$1]! })
                        partial = Engine(catalog: older, deck: deck)
                    }
                case .line(let text):
                    if text.contains("Entity=GameEntity tag=STEP value=MAIN_END"), let current {
                        turns += 1
                        if let clock = current.snapshot().clock {
                            let t = text.dropFirst(2).prefix { $0 != " " }.split(separator: ":").map { Double($0)! }
                            var took = t[0] * 3600 + t[1] * 60 + t[2] - clock.start
                            if took < 0 { took += 24 * 3600 }
                            if took > clock.length { overrun.append(took - clock.length) }
                        } else { untimed += 1 }
                    }
                    current?.consume(text)
                    partial?.consume(text)
                }
            }
            close()
        }
        // The game itself ends a turn between three and four seconds after our zero.
        precondition(untimed == 0 && overrun.allSatisfy { $0 < 4 }, "The clock was wrong")
        print("turns", turns, "past zero by", overrun.sorted().map { String(format: "%.1f", $0) }.joined(separator: " "))
        print("matches", games, "completed", ended, "truncated", incomplete, "plays", plays, "created", created, "draws", draws, "own plays", own, "older table", compared, "seconds", Date().timeIntervalSince(start))
    }

    /// The same card table as it was before these cards came out.
    static func reduced(without ids: Set<String>) throws -> Catalog {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try String(contentsOfFile: "Resources/cards.tsv", encoding: .utf8).split(separator: "\n")
            .filter { !ids.contains(String($0.prefix { $0 != "\t" })) }.joined(separator: "\n")
            .write(to: file, atomically: true, encoding: .utf8)
        return try Catalog(url: file)
    }

    /// Giving up is a loss, whether or not the log goes on to say so.
    static func surrender(_ catalog: Catalog) {
        for mine in [true, false] {
            for rest in [["Truncating log, which has reached the size limit"], [],
                         ["GameState.DebugPrintPower() - TAG_CHANGE Entity=\(mine ? 2 : 3) tag=PLAYSTATE value=LOST",
                          "GameState.DebugPrintPower() - TAG_CHANGE Entity=\(mine ? 3 : 2) tag=PLAYSTATE value=WON",
                          "GameState.DebugPrintPower() - TAG_CHANGE Entity=GameEntity tag=STATE value=COMPLETE"]] {
                let engine = Engine(catalog: catalog, deck: nil)
                func feed(_ body: String) { engine.consume("GameState.DebugPrintPower() - " + body) }
                for (id, player) in [(2, 1), (3, 2)] { feed("Player EntityID=\(id) PlayerID=\(player)") }
                // The first card that we can read is ours.
                feed("FULL_ENTITY - Creating ID=4 CardID=")
                feed("    tag=ZONE value=DECK")
                feed("    tag=CONTROLLER value=1")
                feed("TAG_CHANGE Entity=GameEntity tag=STATE value=RUNNING")
                feed("SHOW_ENTITY - Updating Entity=4 CardID=CORE_GIL_836")
                feed("    tag=ZONE value=HAND")
                precondition(engine.result == nil && engine.snapshot().outcome == .playing)
                feed("TAG_CHANGE Entity=\(mine ? 2 : 3) tag=PLAYSTATE value=CONCEDED")
                rest.forEach(engine.consume)
                let expected: MatchOutcome = mine ? .lost : .won
                precondition(engine.result == expected && engine.snapshot().outcome == (rest.isEmpty ? .playing : expected), "Surrender \(mine) \(rest.count)")
            }
        }
        print("Surrender counts as a loss, also at the very end of a cut log")
    }
    /// The limit belongs to a player, and animations left over from before a turn don't use it up.
    static func turnClock(_ catalog: Catalog) {
        let engine = Engine(catalog: catalog, deck: nil)
        func feed(_ time: String, _ body: String) { engine.consume("D \(time).0000000 GameState.DebugPrintPower() - " + body) }
        func clock() -> TurnClock? { engine.snapshot().clock }
        for (id, name) in [(1, "Someone#1234"), (2, "UNKNOWN HUMAN PLAYER")] {
            feed("23:57:00", "Player EntityID=\(id + 1) PlayerID=\(id)")
            engine.consume("D 23:57:00.0000000 GameState.DebugPrintGame() - PlayerID=\(id), PlayerName=\(name)")
        }
        feed("23:57:00", "TAG_CHANGE Entity=3 tag=CURRENT_PLAYER value=1 ")
        for id in [2, 3] { feed("23:57:00", "    TAG_CHANGE Entity=\(id) tag=TIMEOUT value=45 ") }
        feed("23:57:00", "TAG_CHANGE Entity=GameEntity tag=STEP value=BEGIN_MULLIGAN ")
        precondition(clock() == nil)
        feed("23:57:30", "TAG_CHANGE Entity=GameEntity tag=STEP value=MAIN_ACTION ")
        precondition(clock() == TurnClock(mine: false, start: 86250, length: 45))
        // Two animations one after the other: four seconds of them are left when our turn begins.
        feed("23:57:40", "META_DATA - Meta=SLUSH_TIME Data=6000 InfoCount=0")
        feed("23:57:41", "META_DATA - Meta=SLUSH_TIME Data=3000 InfoCount=0")
        feed("23:57:45", "TAG_CHANGE Entity=GameEntity tag=STEP value=MAIN_END ")
        precondition(clock() == nil)
        // The opponent goes by a name now that never came up before.
        feed("23:57:45", "TAG_CHANGE Entity=Somebody Else#99 tag=TIMEOUT value=55 ")
        feed("23:57:45", "TAG_CHANGE Entity=Somebody Else#99 tag=CURRENT_PLAYER value=0 ")
        feed("23:57:45", "TAG_CHANGE Entity=Someone#1234 tag=CURRENT_PLAYER value=1 ")
        feed("23:57:45", "TAG_CHANGE Entity=GameEntity tag=STEP value=MAIN_ACTION ")
        precondition(clock() == TurnClock(mine: true, start: 86265, length: 49))
        feed("23:59:50", "TAG_CHANGE Entity=GameEntity tag=STEP value=MAIN_END ")
        feed("23:59:50", "TAG_CHANGE Entity=Somebody Else#99 tag=CURRENT_PLAYER value=1 ")
        feed("23:59:50", "TAG_CHANGE Entity=GameEntity tag=STEP value=MAIN_ACTION ")
        precondition(clock() == TurnClock(mine: false, start: 86390, length: 55))
        // Animations announced before midnight still count after it.
        feed("23:59:58", "META_DATA - Meta=SLUSH_TIME Data=9000 InfoCount=0")
        feed("00:00:05", "TAG_CHANGE Entity=Someone#1234 tag=CURRENT_PLAYER value=1 ")
        feed("00:00:05", "TAG_CHANGE Entity=GameEntity tag=STEP value=MAIN_ACTION ")
        precondition(clock() == TurnClock(mine: true, start: 5, length: 47))
        feed("00:00:09", "TAG_CHANGE Entity=Someone#1234 tag=PLAYSTATE value=WON ")
        feed("00:00:09", "TAG_CHANGE Entity=GameEntity tag=STATE value=COMPLETE ")
        precondition(clock() == nil && engine.snapshot().outcome == .won)
        // On the wall clock, also across midnight.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        func date(_ day: Int, _ h: Int, _ m: Int, _ s: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: h, minute: m, second: s))!
        }
        let evening = TurnClock(mine: true, start: 86390.5, length: 75)
        for now in [date(25, 23, 59, 55), date(26, 0, 0, 20), date(26, 0, 1, 30)] {
            precondition(abs(evening.end(near: now, calendar: calendar).timeIntervalSince(date(26, 0, 1, 5)) - 0.5) < 0.001)
        }
        let noon = TurnClock(mine: false, start: 12 * 3600, length: 45)
        precondition(noon.end(near: date(25, 12, 0, 10), calendar: calendar) == date(25, 12, 0, 45))
        print("Turn clock checks passed")
    }

    /// Going back in time undoes a card and everything that followed from it.
    static func rewind(_ catalog: Catalog) {
        let card = catalog.card(id: "CORE_GIL_836")!
        let engine = Engine(catalog: catalog, deck: Deck(name: "", code: "", cards: [card: 3]))
        func feed(_ body: String) { engine.consume("GameState.DebugPrintPower() - " + body) }
        for (id, player) in [(2, 1), (3, 2)] { feed("Player EntityID=\(id) PlayerID=\(player)") }
        for id in 4...8 {
            feed("FULL_ENTITY - Creating ID=\(id) CardID=")
            feed("    tag=CONTROLLER value=\(id < 7 ? 1 : 2)")
            feed("    tag=ZONE value=DECK")
        }
        feed("TAG_CHANGE Entity=GameEntity tag=STATE value=RUNNING")
        feed("SHOW_ENTITY - Updating Entity=4 CardID=\(card.id)")
        feed("    tag=ZONE value=HAND")
        feed("TAG_CHANGE Entity=GameEntity tag=STEP value=MAIN_READY")
        feed("TAG_CHANGE Entity=GameEntity tag=TURN value=1")
        feed("TAG_CHANGE Entity=7 tag=ZONE value=HAND")
        for time in 1...2 {
            // The card is played, draws one, and makes two that aren't in any deck.
            feed("BLOCK_START BlockType=PLAY Entity=[entityName=a id=4 zone=\(time == 1 ? "HAND" : "PLAY") zonePos=1 cardId=\(card.id) player=1] EffectCardId=x Target=0")
            feed("TAG_CHANGE Entity=4 tag=ZONE value=PLAY")
            feed("SHOW_ENTITY - Updating Entity=5 CardID=\(card.id)")
            feed("    tag=ZONE value=HAND")
            for id in [18 + 2 * time, 19 + 2 * time] {
                feed("FULL_ENTITY - Creating ID=\(id) CardID=\(id % 2 == 0 ? card.id : "")")
                feed("    tag=CONTROLLER value=\(id % 2 + 1)")
                feed("    tag=ZONE value=HAND")
            }
            feed("BLOCK_END")
            let s = engine.snapshot()
            precondition(s.ownPlays?.count == 1 && s.draws.count == 1 && s.myHandCount == 2 && s.theirHandCount == 2 && s.myDeckCount == 1)
            guard time == 1 else { break }
            feed("BLOCK_START BlockType=GAME_RESET Entity=[entityName=a id=4 zone=PLAY zonePos=1 cardId=\(card.id) player=1] EffectCardId=x")
            feed("    RESET_GAME")
            for (id, zone) in [(4, "HAND"), (5, "DECK"), (6, "DECK"), (7, "HAND"), (8, "DECK")] {
                feed("    FULL_ENTITY - Updating [entityName=a id=\(id) zone=\(zone) zonePos=0 cardId= player=\(id < 7 ? 1 : 2)] CardID=\(id == 4 ? card.id : "")")
                feed("        tag=CONTROLLER value=\(id < 7 ? 1 : 2)")
                feed("        tag=ZONE value=\(zone)")
            }
            feed("BLOCK_END")
            let back = engine.snapshot()
            precondition(back.ownPlays == [] && back.draws.isEmpty && back.hand == [card] && back.theirHandCount == 1 && back.myDeckCount == 2)
        }
        // The same for a card of the opponent's that nobody has seen yet.
        for time in 1...2 {
            feed("BLOCK_START BlockType=PLAY Entity=[entityName=b id=7 zone=HAND zonePos=1 cardId= player=2] EffectCardId=x Target=0")
            if time == 1 {
                feed("SHOW_ENTITY - Updating Entity=7 CardID=\(card.id)")
                feed("    tag=ZONE value=PLAY")
            }
            feed("BLOCK_END")
            precondition(engine.snapshot().plays.count == (time == 1 ? 1 : 0))
            if time == 2 {
                feed("SHOW_ENTITY - Updating Entity=7 CardID=\(card.id)")
                precondition(engine.snapshot().plays == [SeenPlay(card: card, turn: 1)])
                break
            }
            feed("BLOCK_START BlockType=GAME_RESET Entity=[entityName=b id=7 zone=PLAY zonePos=1 cardId=\(card.id) player=2] EffectCardId=x")
            for id in [4, 5, 6, 7, 8, 22, 23] {
                feed("    FULL_ENTITY - Updating [entityName=b id=\(id) zone=x zonePos=0 cardId= player=1] CardID=")
                if id == 7 { feed("        tag=ZONE value=HAND") }
            }
            feed("BLOCK_END")
            precondition(engine.snapshot().plays.isEmpty)
        }
        print("Rewind checks passed")
    }

    static func unlistedCards(_ catalog: Catalog) {
        let card = catalog.card(id: "CORE_GIL_836")!
        let engine = Engine(catalog: catalog, deck: Deck(name: "", code: "", cards: [card: 1, .unlisted: 2]))
        func feed(_ body: String) { engine.consume("GameState.DebugPrintPower() - " + body) }
        for (id, player) in [(2, 1), (3, 2)] { feed("Player EntityID=\(id) PlayerID=\(player)") }
        for id in 4...6 {
            feed("FULL_ENTITY - Creating ID=\(id) CardID=")
            feed("    tag=CONTROLLER value=1")
            feed("    tag=ZONE value=DECK")
        }
        feed("TAG_CHANGE Entity=GameEntity tag=STATE value=RUNNING")
        feed("SHOW_ENTITY - Updating Entity=4 CardID=\(card.id)")
        feed("    tag=ZONE value=HAND")
        feed("TAG_CHANGE Entity=GameEntity tag=STEP value=MAIN_READY")
        // A brand-new card, then a new core reprint whose older print is known.
        for (id, name) in [(5, "NEW_001"), (6, "CORE_TLC_464")] {
            precondition(catalog.card(id: name) == nil)
            feed("SHOW_ENTITY - Updating Entity=\(id) CardID=\(name)")
            feed("    tag=ZONE value=HAND")
            let s = engine.snapshot()
            precondition(s.remaining == (id == 5 ? [.unlisted: 1] : [:]) && s.warning == nil && s.draws.last?.card == .unlisted)
        }
        print("Unlisted card checks passed")
    }

    /// What the opponent's deck shows before the first turn, how big it is, and our cards that were split.
    static func opening(_ catalog: Catalog) {
        let engine = Engine(catalog: catalog, deck: nil)
        func feed(_ body: String) { engine.consume("GameState.DebugPrintPower() - " + body) }
        func make(_ id: Int, _ side: Int, _ zone: String, _ card: String = "", _ tags: [String: Int] = [:]) {
            feed("FULL_ENTITY - Creating ID=\(id) CardID=\(card)")
            for tag in ["CONTROLLER value=\(side)", "ZONE value=\(zone)"]+tags.sorted(by: { $0.key < $1.key }).map({ "\($0.key) value=\($0.value)" }) { feed("    tag="+tag) }
        }
        func show(_ id: Int, _ card: String) { feed("SHOW_ENTITY - Updating Entity=\(id) CardID=\(card)"); feed("    tag=ZONE value=DECK") }
        for (id, player) in [(2, 1), (3, 2)] { feed("Player EntityID=\(id) PlayerID=\(player)") }
        for id in 4..<8 { make(id, 1, "DECK") }
        for id in 8..<13 { make(id, 2, "DECK") }
        precondition(engine.snapshot().shownFirst == nil)
        feed("TAG_CHANGE Entity=GameEntity tag=STATE value=RUNNING")
        feed("SHOW_ENTITY - Updating Entity=4 CardID=CORE_CS2_024"); feed("    tag=ZONE value=HAND")
        show(9, "JAIL_397"); show(5, "CORE_CS2_029")
        feed("TAG_CHANGE Entity=GameEntity tag=STEP value=BEGIN_MULLIGAN")
        show(10, "CATA_206")
        let first = engine.snapshot()
        precondition(first.shownFirst?.map(\.id) == ["JAIL_397", "CATA_206"], "Only the opponent's: \(first.shownFirst ?? [])")
        precondition(first.theirFirstCount == 5 && first.plays.isEmpty)
        // Later on, something that is shown needn't be from their deck, and tells about itself in other ways.
        feed("TAG_CHANGE Entity=GameEntity tag=STEP value=MAIN_READY")
        feed("TAG_CHANGE Entity=2 tag=CURRENT_PLAYER value=1 "); feed("TAG_CHANGE Entity=GameEntity tag=TURN value=1 ")
        feed("TAG_CHANGE Entity=GameEntity tag=STEP value=MAIN_ACTION ")
        show(11, "CORE_EX1_246")
        precondition(engine.snapshot().shownFirst?.count == 2 && engine.snapshot().theirFirstCount == 5)
        // Old records don't have either.
        let whole = try! JSONEncoder().encode(engine.snapshot())
        var fields = try! JSONSerialization.jsonObject(with: whole) as! [String: Any]
        precondition(fields["shownFirst"] != nil && fields["theirFirstCount"] != nil)
        (fields["shownFirst"], fields["theirFirstCount"]) = (nil, nil)
        let old = try! JSONDecoder().decode(MatchSnapshot.self, from: JSONSerialization.data(withJSONObject: fields))
        precondition(old.shownFirst == nil && old.theirFirstCount == nil)
        print("Opening checks passed")
    }
}
