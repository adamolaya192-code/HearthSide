import Foundation

/// One match. The caller creates this on CREATE_GAME and supplies complete log lines.
/// Ignore PowerTaskList: it repeats the events after animations have run.
final class Engine {
    private final class Entity {
        let id: Int
        var controller = 0 {
            didSet {
                // Some creations print ZONE first. Keep the side of the source
                // deck across a simultaneous controller + zone change (theft).
                if zone == "DECK" && deckSide == 0 { deckSide = controller }
            }
        }
        var zone = ""
        var deckSide = 0
        var position = 0
        var pendingDrawTurn: Int?
        var cardID = ""
        var heroClass = ""
        // An initial deck slot retains its identity even after transforming,
        // changing controller, or leaving and returning to the deck.
        var originalOwner = 0
        var originalID = ""
        var transformed = false
        var kind = "" // MINION
        var dormant = false
        // Only for the opponent's cards.
        var playedRound = 0
        var arrival = 0 // order in which secrets appeared
        var isSecret = false // not a quest, which shares the zone
        var quiet = Set<QuietCue>()
        var others = Set<String>()
        // For adding up damage.
        var numbers: [String: Int] = [:]
        var arrived = 0 // the round in which it took its present place on the board

        init(_ id: Int) { self.id = id }
    }

    /// Something we did while the opponent had secrets that could have answered it.
    private struct Deed {
        enum Kind { case play(Int), attack(by: Int, on: Int), lateDeath, turnEnd }
        let kind: Kind
        let watching: [Int]
        let room: Bool
        let prey: Set<Int>
        var answered = false
    }
    /// Where the lists stood when a card was played, because a rewind goes back there.
    private struct Mark {
        let plays, ownPlays, draws, cards, offers: Int
    }
    /// One entry of the game's own list of what we can do now.
    private struct Option {
        let id: Int
        let isLegal: Bool
        var targets: Set<Int> = []
        var behind: Set<Int> = [] // could be targets, if it weren't for a taunt
    }

    private let catalog: Catalog
    private let deck: Deck?
    private var entities: [Int: Entity] = [:]
    private var current: Entity?
    private var currentIsReveal = false
    private var gameEntity = 1
    private var names: [String: Int] = [:]
    private var playerEntity: [Int: Int] = [:]
    private var heroEntity: [Int: Int] = [:]
    private var me = 0
    private var started = false
    private var atMulligan = true
    /// Known a moment before the game itself is over.
    private(set) var result: MatchOutcome?
    private var state = MatchSnapshot()
    private var draws: [Draw] = []
    // The PLAY block usually precedes the SHOW_ENTITY that reveals its identity.
    private var plays: [(turn: Int, card: Card?, created: Bool)] = []
    private var ownPlays: [SeenPlay] = []
    private var pending: [Int: Int] = [:]
    private var depth = 0 // of open blocks, which continue across packets
    private var marks: [Int: Mark] = [:]
    private var rewind: (depth: Int, listed: Set<Int>)?
    // The time limit
    private var line = ""
    private var lastTime = 0.0, days = 0.0
    private var limits: [Int: Double] = [:]
    private var owner = 0 // of the current turn
    private var animated = 0.0 // when the announced animations will be over
    private var clock: TurnClock?
    // The opponent's secrets
    private var round = 0 // counts the turns of both players
    private var cardsThisTurn = 0
    private var arrivals = 0
    private var deed: Deed?
    private var late: Deed?
    // What we can do
    private var acting = 0 // whose turn it is, once they can act
    private var options: [Option]?
    private var isSettled = false // nothing has happened since
    private var offers: [Offer] = [] // what we could choose from in this turn
    private var listed: Int? // the one that the next lines are about
    private var offered = 0 // in the whole match. A rewind doesn't count back, because it offers something else.
    // What the opponent plays with
    private var firstShown: [Int] = [] // cards of both decks that were turned over before the first turn
    private var firstCounts: [Int: Int] = [:] // of cards in each deck

    init(catalog: Catalog, deck: Deck?) {
        self.catalog = catalog
        self.deck = deck
    }

    func consume(_ line: String) {
        guard state.outcome == .playing else { return }
        if line.hasPrefix("Truncating log") {
            state.outcome = result ?? .incomplete
            state.warning = "日志已截断，记牌暂停"
            return
        }
        self.line = line
        // Timestamps normally occupy 19 bytes. Accept stripped or variable-width
        // prefixes as well for replays recorded by different client builds.
        var row = line[...]
        if !row.hasPrefix("GameState.") {
            let offset = row.utf8.dropFirst(19).startIndex
            if row.utf8[offset...].starts(with: "GameState.".utf8) {
                row = row[offset...]
            } else if let p = row.range(of: "GameState.", options: .literal) {
                row = row[p.lowerBound...]
            } else { return }
        }
        while row.last?.isWhitespace == true { row.removeLast() }
        if row.hasPrefix("GameState.DebugPrintGame() - ") {
            metadata(row.dropFirst("GameState.DebugPrintGame() - ".count))
            return
        }
        if row.hasPrefix("GameState.DebugPrintOptions() - ") {
            option(row.dropFirst("GameState.DebugPrintOptions() - ".count).drop(while: { $0 == " " }))
            return
        }
        guard row.hasPrefix("GameState.DebugPrintPower() - ") else {
            if row.hasPrefix("GameState.DebugPrintEntityChoices() - ") {
                offer(row.dropFirst("GameState.DebugPrintEntityChoices() - ".count).drop(while: { $0 == " " }))
            }
            // What we click mostly comes first, and tells right away. If the time is up, there may be only the second one.
            for start in ["GameState.SendChoices() - ", "GameState.DebugPrintEntitiesChosen() - "] where row.hasPrefix(start) {
                take(row.dropFirst(start.count).drop(while: { $0 == " " }))
            }
            return
        }
        isSettled = false
        let body = row.dropFirst("GameState.DebugPrintPower() - ".count).drop(while: { $0 == " " })
        if body.hasPrefix("tag=") {
            if let current { initialTag(body, on: current) }
            return
        }
        current = nil
        currentIsReveal = false
        if body.hasPrefix("TAG_CHANGE Entity=") {
            tagChange(body.dropFirst("TAG_CHANGE Entity=".count))
        } else if body.hasPrefix("FULL_ENTITY ") || body.hasPrefix("SHOW_ENTITY ") || body.hasPrefix("CHANGE_ENTITY ") {
            update(body)
        } else if body.hasPrefix("BLOCK_START ") {
            open(body.dropFirst("BLOCK_START BlockType=".count))
        } else if body.hasPrefix("BLOCK_END") {
            close()
        } else if body.hasPrefix("META_DATA - Meta=SLUSH_TIME Data=") {
            if let now = time(), let length = body.number(" Data=") { animated = max(animated, now) + Double(length) / 1000 }
        } else if body.hasPrefix("HIDE_ENTITY - Entity=") {
            tagChange(body.dropFirst("HIDE_ENTITY - Entity=".count))
        } else if body.hasPrefix("Player EntityID="), let id = body.number("EntityID="),
                  let side = body.number("PlayerID=") {
            playerEntity[id] = side
            current = entity(id)
            current?.controller = side
        } else if body.hasPrefix("GameEntity EntityID="), let id = body.number("EntityID=") {
            gameEntity = id
        }
    }

    private func open(_ block: Substring) {
        if !started { freezeDecks() }
        depth += 1
        if block.hasPrefix("PLAY Entity=") {
            play(block.dropFirst("PLAY Entity=".count))
        } else if depth == 1, block.hasPrefix("ATTACK Entity=") {
            attack(block.dropFirst("ATTACK Entity=".count))
        } else if block.hasPrefix("GAME_RESET Entity=") {
            rewind = (depth, [])
            if let id = block.dropFirst("GAME_RESET Entity=".count).entityNumber, let mark = marks[id] { goBack(to: mark) }
        }
    }

    private func close() {
        if let done = rewind, done.depth == depth { finishRewind(done.listed) }
        depth = max(0, depth - 1)
        if depth == 0, let deed {
            if case .turnEnd = deed.kind { return }
            self.deed = nil
            settle(deed)
        }
    }

    /// The card is about to be played again, so whatever its first try led to never happened.
    private func goBack(to mark: Mark) {
        plays.removeLast(max(0, plays.count - mark.plays))
        pending = pending.filter { $0.value < mark.plays }
        ownPlays.removeLast(max(0, ownPlays.count - mark.ownPlays))
        draws.removeLast(max(0, draws.count - mark.draws))
        cardsThisTurn = mark.cards
        offers.removeLast(max(0, offers.count - mark.offers))
        listed = nil
        deed = nil
        late = nil
    }

    /// The game lists everything that exists after a rewind.
    private func finishRewind(_ listed: Set<Int>) {
        rewind = nil
        for e in entities.values where !listed.contains(e.id) && playerEntity[e.id] == nil
            && ["HAND", "PLAY", "DECK", "SECRET"].contains(e.zone) {
            e.pendingDrawTurn = nil
            e.zone = "REMOVEDFROMGAME"
        }
    }

    /// Seconds on a clock that runs on after midnight. Nil for lines without a time.
    private func time() -> TimeInterval? {
        let parts = line.dropFirst(2).prefix { $0 != " " }.split(separator: ":")
        guard parts.count == 3, let h = Double(parts[0]), let m = Double(parts[1]), let s = Double(parts[2]) else { return nil }
        let now = h * 3600 + m * 60 + s
        if now + 3600 < lastTime { days += 1 }
        lastTime = now
        return days * 24 * 3600 + now
    }

    /// The opponent's name comes up only once the match has begun, so an unknown name is theirs.
    private func player(_ ref: Substring) -> Int? {
        if let id = Int(ref) { return playerEntity[id] }
        if let known = names[String(ref)] { return known }
        // A rewind lists the players anew, without the number behind their names.
        if let known = names.first(where: { $0.key.prefix { $0 != "#" } == ref })?.value { return known }
        return me == 0 || ref == "GameEntity" || ref.first == "[" ? nil : 3 - me
    }

    private func metadata(_ text: Substring) {
        if text.hasPrefix("FormatType=") { state.format = String(text.dropFirst("FormatType=".count)) }
        if text.hasPrefix("GameType=") { state.gameType = String(text.dropFirst("GameType=".count)) }
        if text.hasPrefix("PlayerID="), let id = text.number("PlayerID="),
           let name = text.after(", PlayerName="), !name.isEmpty, (1...2).contains(id) {
            if name == "UNKNOWN HUMAN PLAYER" {
                if me == 0 { me = 3 - id }
            } else {
                names[String(name)] = id
            }
        }
    }

    private func entity(_ id: Int) -> Entity {
        if let old = entities[id] { return old }
        let value = Entity(id)
        entities[id] = value
        return value
    }

    private func freezeDecks() {
        started = true
        for e in entities.values where e.zone == "DECK" {
            e.originalOwner = e.controller
            e.originalID = e.cardID
            firstCounts[e.controller, default: 0] += 1
        }
    }

    private func finishMulligan() {
        guard atMulligan else { return }
        atMulligan = false
        guard me != 0 else { return }
        // The Coin and any start-of-game generated cards never occupied
        // original deck slots. Snapshot values before any in-hand transforms.
        let hand = entities.values.filter {
            $0.originalOwner == me && $0.controller == me && $0.zone == "HAND"
        }.sorted { ($0.position, $0.id) < ($1.position, $1.id) }
        guard !hand.isEmpty, hand.allSatisfy({ !$0.cardID.isEmpty }) else { return }
        state.opening = hand.map { cardInHand($0) }
    }

    private func cardInHand(_ e: Entity) -> Card {
        if !e.transformed, e.originalOwner == me, let deck,
           let card = originalCard(e.cardID, in: deck) { return card }
        return visibleCard(e.cardID)
    }

    private func move(_ e: Entity, to zone: String, canDraw: Bool) {
        guard e.zone != zone else { return }
        // A reveal and a later TAG_CHANGE can describe the same transition.
        // Only the actual edge from our deck into our hand produces a draw.
        e.pendingDrawTurn = nil
        if e.isSecret, e.zone == "SECRET" { answered() }
        if zone == "SECRET" {
            if e.cardID.isEmpty { e.isSecret = true }
            // A rewind only puts it back where it was.
            if rewind == nil || e.arrival == 0 {
                arrivals += 1
                e.arrival = arrivals
                e.quiet = []
                e.others = []
            }
        }
        if zone == "GRAVEYARD", e.zone == "PLAY", rewind == nil, late == nil, e.kind == "MINION",
           e.controller == 3 - me, owner == me, e.playedRound > 0, e.playedRound == round - 1 {
            late = watch(.lateDeath)
        }
        if canDraw, !atMulligan, me != 0, e.controller == me,
           e.zone == "DECK", e.deckSide == me, zone == "HAND" {
            e.pendingDrawTurn = max(1, state.turn)
        }
        e.zone = zone
        if zone == "PLAY" { e.arrived = round }
        if zone == "DECK" { e.deckSide = e.controller }
        confirmDraw(e)
    }

    private func confirmDraw(_ e: Entity) {
        // Occasionally the ID is revealed after the hand transition.
        guard let turn = e.pendingDrawTurn, !e.cardID.isEmpty, e.controller == me else { return }
        draws.append(Draw(card: cardInHand(e), turn: turn, entityID: e.id))
        e.pendingDrawTurn = nil
    }

    private func initialTag(_ text: Substring, on e: Entity) {
        count(text, on: e)
        if text.hasPrefix("tag=ZONE value=") {
            // FULL_ENTITY updates can restore an entire board after a rewind.
            // They are state snapshots, not individual draws.
            move(e, to: String(text.dropFirst("tag=ZONE value=".count)), canDraw: currentIsReveal)
            // During the opening draw, only our hand receives visible card IDs.
            if atMulligan && me == 0 && e.zone == "HAND" && !e.cardID.isEmpty && e.originalOwner != 0 {
                me = e.controller
            }
        } else if text.hasPrefix("tag=CONTROLLER value="), let side = text.number("value=") {
            // A rewind lists everyone again, who then still isn't new here.
            if side != e.controller { e.arrived = round }
            e.controller = side
        } else if text.hasPrefix("tag=ZONE_POSITION value=") {
            e.position = text.number("value=") ?? 0
        } else if text.hasPrefix("tag=CLASS value=") && e.heroClass.isEmpty {
            e.heroClass = String(text.dropFirst("tag=CLASS value=".count))
        } else if text.hasPrefix("tag=HERO_ENTITY value="), let id = text.number("value="), heroEntity[e.controller] == nil {
            heroEntity[e.controller] = id
        } else if text.hasPrefix("tag=CARDTYPE value=") {
            e.kind = String(text.dropFirst("tag=CARDTYPE value=".count))
        } else if text == "tag=DORMANT value=1" {
            e.dormant = true
        } else if text == "tag=SECRET value=1" {
            e.isSecret = true
        } else if text.hasPrefix("tag=TIMEOUT value="), let side = playerEntity[e.id], let limit = text.number("value=") {
            limits[side] = Double(limit)
        } else if text == "tag=CURRENT_PLAYER value=1", let side = playerEntity[e.id] {
            owner = side
        }
    }

    private func update(_ body: Substring) {
        guard let id = body.number(" id=") ?? body.number("Entity=") ?? body.number(" ID=") else {
            // A rewind lists the players by name.
            guard let name = body.after("FULL_ENTITY - Updating "), let end = name.range(of: " CardID=", options: .backwards),
                  let side = player(name[..<end.lowerBound]), let id = playerID(side) else { return }
            current = entity(id)
            current?.numbers = [:]
            return
        }
        let e = entity(id)
        current = e
        currentIsReveal = body.hasPrefix("SHOW_ENTITY ")
        if body.hasPrefix("FULL_ENTITY ") {
            rewind?.listed.insert(id)
            e.dormant = false // only what is true gets listed
            e.numbers = [:]
        }
        if body.hasPrefix("CHANGE_ENTITY ") {
            e.pendingDrawTurn = nil
            if e.originalOwner != 0 && !e.transformed && e.originalID.isEmpty {
                e.originalID = body.token(" cardId=") ?? ""
            }
            e.transformed = true
            e.arrived = round // it can't attack at once
        }
        guard let cid = body.token(" CardID=") else { return }
        if e.zone == "SECRET", e.isSecret, e.cardID.isEmpty {
            // Nobody can have the same secret up twice.
            for other in entities.values where isHidden(other) && other.id != id { other.others.insert(cid) }
            answered()
        }
        e.cardID = cid
        if e.originalOwner != 0 && !e.transformed && e.originalID.isEmpty { e.originalID = cid }
        if currentIsReveal { confirmDraw(e) }
        // Those with an effect as the match begins.
        if currentIsReveal, round <= 1, acting == 0, e.originalOwner != 0, !firstShown.contains(id) { firstShown.append(id) }
        if let index = pending.removeValue(forKey: id) { plays[index].card = visibleCard(cid) }
    }

    private func tagChange(_ body: Substring) {
        guard let space = body.lastIndex(of: " ") else { return }
        let tail = body[body.index(after: space)...]
        guard tail.hasPrefix("value=") else { return }
        let value = tail.dropFirst(6)
        let lead = body[..<space]
        guard let sep = lead.lastIndex(of: " ") else { return }
        let tag = lead[lead.index(after: sep)...]
        let ref = lead[..<sep]
        switch tag {
        case "tag=ZONE", "tag=CONTROLLER":
            guard let id = ref.entityNumber else { return }
            let e = entity(id)
            if tag == "tag=ZONE" {
                if value == "HAND" && e.cardID.isEmpty && me != 0 && e.controller == me, let cid = ref.token(" cardId=") {
                    e.cardID = cid
                    if !e.transformed && e.originalID.isEmpty { e.originalID = cid }
                }
                move(e, to: String(value), canDraw: true)
            } else if let side = Int(value), side != e.controller {
                e.controller = side
                e.arrived = round
            }
        case "tag=ZONE_POSITION":
            if let id = ref.entityNumber { entities[id]?.position = Int(value) ?? 0 }
        case "tag=TURN":
            if ref == "GameEntity" || Int(ref) == gameEntity, let n = Int(value), n > 0 {
                state.turn = n / 2 + n % 2
                round = n
            }
        case "tag=STEP", "tag=NEXT_STEP":
            if value == "MAIN_READY" { finishMulligan() }
            if tag == "tag=STEP" { step(value) }
        case "tag=TIMEOUT":
            if let side = player(ref), let limit = Double(value) { limits[side] = limit }
        case "tag=CURRENT_PLAYER":
            if value == "1", let side = player(ref) { owner = side }
        case "tag=NUM_CARDS_PLAYED_THIS_TURN":
            if player(ref) == me, let n = Int(value) { cardsThisTurn = n }
        case "tag=DORMANT":
            if let id = ref.entityNumber, let e = entities[id] {
                if e.dormant { e.arrived = round }
                e.dormant = value == "1"
            }
        case "tag=SECRET":
            if value == "1", let id = ref.entityNumber { entity(id).isSecret = true }
        case "tag=CLASS":
            if let id = ref.entityNumber, entity(id).heroClass.isEmpty { entity(id).heroClass = String(value) }
        case "tag=CARDTYPE":
            if let id = ref.entityNumber { entity(id).kind = String(value) }
        case "tag=STATE":
            if value == "RUNNING" && !started { freezeDecks() }
            if value == "COMPLETE" {
                state.outcome = result ?? .incomplete
                if result == nil { state.warning = "未能确认胜负" }
            }
        case "tag=PLAYSTATE":
            guard let player = player(ref), me != 0 else { return }
            // Whoever gives up has lost, even if nothing more is logged.
            if value == "CONCEDED" { result = player == me ? .lost : .won }
            guard player == me else { return }
            if value == "WON" { result = .won }
            if value == "LOST" { result = .lost }
            if value == "TIED" || value == "DRAW" { result = .tied }
        default:
            let name = String(tag.dropFirst("tag=".count))
            guard Self.counted.contains(name), let n = Int(value),
                  let id = ref.entityNumber ?? player(ref).flatMap(playerID) else { return }
            entity(id).numbers[name] = n
        }
    }

    private func play(_ body: Substring) {
        guard me != 0 else { return }
        let ref = body.range(of: " EffectCardId=", options: .literal).map { body[..<$0.lowerBound] } ?? body
        guard let id = ref.entityNumber, let e = entities[id] else { return }
        // The inline description can still say DECK immediately after a draw.
        // Prefer the last explicit tag change over this cached description.
        let player = e.controller == 0 ? ref.number(" player=") : e.controller
        let zone = e.zone.isEmpty ? ref.token(" zone=") : e.zone
        // Location activations and hero powers also emit PLAY; count hand plays only.
        guard zone == "HAND", player == me || player == 3 - me else { return }
        marks[id] = Mark(plays: plays.count, ownPlays: ownPlays.count, draws: draws.count, cards: cardsThisTurn, offers: offers.count)
        if player == me {
            if depth == 1 { begin(.play(id)) }
            let cid = ref.token(" cardId=") ?? e.cardID
            if !cid.isEmpty { ownPlays.append(SeenPlay(card: visibleCard(cid), turn: max(1, state.turn))) }
            return
        }
        let cid = ref.token(" cardId=") ?? (ref.first == "[" ? "" : e.cardID)
        if cid.isEmpty { pending[id] = plays.count }
        e.playedRound = round
        // Coins, discoveries, tokens and stolen cards never held a starting deck slot.
        let created = e.originalOwner != player || e.transformed
        plays.append((max(1, state.turn), cid.isEmpty ? nil : visibleCard(cid), created))
    }

    // MARK: The time limit

    private func step(_ value: Substring) {
        settleLate()
        if let deed, case .turnEnd = deed.kind {
            self.deed = nil
            settle(deed)
        }
        if value.hasPrefix("MAIN_") {
            acting = value == "MAIN_ACTION" ? owner : 0
            options = nil
            (offers, listed) = ([], nil)
        }
        if value == "MAIN_ACTION" {
            guard let now = time(), let limit = limits[owner], me != 0 else { clock = nil; return }
            clock = TurnClock(mine: owner == me, start: now.truncatingRemainder(dividingBy: 24 * 3600),
                              length: limit + max(0, animated - now))
        } else if value == "MAIN_END" {
            clock = nil
            begin(.turnEnd)
        }
    }

    // MARK: What the opponent's secrets left unanswered

    private func isHidden(_ e: Entity) -> Bool {
        e.zone == "SECRET" && e.cardID.isEmpty && me != 0 && e.controller == 3 - me
    }

    /// Everything that takes up one of the seven places on the board.
    private func board(_ side: Int) -> [Entity] {
        entities.values.filter { $0.zone == "PLAY" && $0.controller == side && ($0.kind == "MINION" || $0.kind == "LOCATION") }
    }
    private var hasRoom: Bool { board(3 - me).count < 7 }
    private var prey: Set<Int> { Set(board(me).filter { $0.kind == "MINION" && !$0.dormant }.map(\.id)) }

    /// Secrets only go off in our turn.
    private func watch(_ kind: Deed.Kind) -> Deed? {
        guard me != 0, owner == me else { return nil }
        let watching = entities.values.filter(isHidden).map(\.id)
        return watching.isEmpty ? nil : Deed(kind: kind, watching: watching, room: hasRoom, prey: prey)
    }

    private func begin(_ kind: Deed.Kind) {
        settleLate()
        deed = watch(kind)
    }

    /// One secret can keep another from going off, so then the others prove nothing.
    private func answered() {
        deed?.answered = true
        late?.answered = true
    }

    /// Deaths are announced after the block that caused them.
    private func settleLate() {
        guard let late else { return }
        self.late = nil
        settle(late)
    }

    private func attack(_ body: Substring) {
        guard let end = body.range(of: " EffectCardId=", options: .literal),
              let by = body[..<end.lowerBound].entityNumber,
              let on = body[end.upperBound...].after(" Target=")?.entityNumber,
              entities[by]?.controller == me, entities[on]?.controller == 3 - me else { return }
        begin(.attack(by: by, on: on))
    }

    private func settle(_ deed: Deed) {
        guard !deed.answered else { return }
        var cues: [SecretCue] = []
        switch deed.kind {
        case .play(let id):
            guard let e = entities[id] else { return }
            if e.kind == "SPELL" { cues.append(.spell) }
            if e.kind == "MINION", e.zone == "PLAY", e.controller == me, !e.dormant { cues.append(.minion) }
            if cardsThisTurn == 3 { cues.append(.thirdCard) }
        case .attack(let by, let on):
            if entities[on]?.kind == "HERO" { cues.append(.attackedHero) }
            if entities[on]?.kind == "MINION" { cues.append(.attackedMinion) }
            if entities[by]?.kind == "MINION" { cues.append(.minionAttacked) }
        case .lateDeath: cues.append(.lateDeath)
        case .turnEnd: cues.append(.turnEnd)
        }
        let room = deed.room && hasRoom, prey = !deed.prey.isDisjoint(with: prey)
        for id in deed.watching {
            guard let e = entities[id], isHidden(e) else { continue }
            e.quiet.formUnion(cues.map { QuietCue(cue: $0, room: room, prey: prey) })
        }
    }

    private func secrets(_ opponentClass: String) -> [HiddenSecret] {
        let up = entities.values.filter { $0.zone == "SECRET" && $0.isSecret && $0.controller == 3 - me }
        let known = Set(up.map(\.cardID)).subtracting([""])
        return up.sorted { $0.arrival < $1.arrival }.map { e in
            HiddenSecret(entityID: e.id, heroClass: e.heroClass.isEmpty ? opponentClass : e.heroClass,
                         card: e.cardID.isEmpty ? nil : visibleCard(e.cardID), quiet: e.quiet,
                         others: e.others.union(known).subtracting([e.cardID]))
        }
    }

    // MARK: What could happen to either hero

    /// The log is full of numbers. These are the ones that damage or the whole position depends on.
    private static let counted = Piece.counted.union(["VENOMOUS", "DEATHRATTLE", "SPELLPOWER"])

    private func count(_ text: Substring, on e: Entity) {
        guard let end = text.range(of: " value=", options: .literal), let n = Int(text[end.upperBound...]) else { return }
        let name = String(text[..<end.lowerBound].dropFirst("tag=".count))
        if Self.counted.contains(name) { e.numbers[name] = n }
    }

    private func playerID(_ side: Int) -> Int? { playerEntity.first { $0.value == side }?.key }

    /// The game prints this list every time that we can act. It settles taunts, rush,
    /// freezing and so on, so that nobody has to work out here who may hit whom.
    private func option(_ text: Substring) {
        if text.hasPrefix("id=") {
            options = []
            isSettled = true
        } else if text.hasPrefix("option "), let id = text.after(" mainEntity=")?.entityNumber {
            options?.append(Option(id: id, isLegal: text.contains(" error=NONE")))
        } else if text.hasPrefix("option ") {
            options?.append(Option(id: 0, isLegal: false)) // ending the turn
        } else if text.hasPrefix("subOption ") {
            options?.append(Option(id: 0, isLegal: false)) // what follows are the targets of one choice, not of the card
        } else if text.hasPrefix("target "), let last = options?.indices.last, let id = text.after(" entity=")?.entityNumber {
            if text.contains(" error=NONE") { options![last].targets.insert(id) }
            else if text.contains(" error=REQ_TARGET_TAUNTER") { options![last].behind.insert(id) }
        }
    }

    /// What the game lets us choose from. The opponent's choices are listed as well, without telling what they are.
    private func offer(_ text: Substring) {
        if text.hasPrefix("id=") {
            listed = nil
            guard me != 0, !text.contains(" ChoiceType=MULLIGAN "), text.hasSuffix(" CountMax=1"), let id = text.number("id="),
                  let name = text.after(" Player="), let end = name.range(of: " TaskList=", options: .backwards), player(name[..<end.lowerBound]) == me else { return }
            listed = offers.count
            offered += 1
            offers.append(Offer(number: offered, id: id, isTarget: text.contains(" ChoiceType=TARGET ")))
        } else if let listed, text.hasPrefix("Source=") {
            offers[listed].source = text.dropFirst("Source=".count).entityNumber ?? 0
        } else if let listed, text.hasPrefix("Entities["), let one = text.after("]="), let id = one.entityNumber {
            // After a rewind, the line still has the name of what this was before.
            let now = entity(id).cardID
            offers[listed].options.append((id, now.isEmpty ? one.token(" cardId=") ?? "" : now))
        }
    }

    private func take(_ text: Substring) {
        if text.hasPrefix("id=") {
            listed = offers.lastIndex { $0.id == text.number("id=") }
            if let listed, offers[listed].taken == nil { offers[listed].taken = [] }
        } else if let listed, let id = text.after("]=")?.entityNumber, offers[listed].taken?.contains(id) == false {
            offers[listed].taken?.append(id)
        }
    }

    private func hero(_ side: Int) -> Entity? {
        entities.values.filter { $0.zone == "PLAY" && $0.kind == "HERO" && $0.controller == side }.max { $0.id < $1.id }
    }

    private func combat() -> Combat? {
        guard !atMulligan, round > 0, let own = hero(me), let other = hero(3 - me),
              let mine = side(own), let theirs = side(other) else { return nil }
        var result = Combat(mine: mine, theirs: theirs, isOurTurn: owner == me, threat: threat(from: other))
        guard acting == me, let options, let id = playerID(me), let player = entities[id]?.numbers,
              let crystals = player["RESOURCES"] else { return result }
        result.isSettled = isSettled
        // Crystals locked by Overload are among the used ones.
        result.mana = max(0, crystals + (player["TEMP_RESOURCES"] ?? 0) - (player["RESOURCES_USED"] ?? 0))
        result.spellDamage = max(0, player["CURRENT_SPELLPOWER_BASE"] ?? 0)
        result.lastingSpellDamage = min(result.spellDamage, board(me).reduce(0) { $0 + ($1.numbers["SPELLPOWER"] ?? 0) })
        result.room = max(0, 7 - board(me).count)
        let deck = entities.values.filter { $0.zone == "DECK" && $0.controller == me }
        result.deckCount = deck.count
        result.strangers = deck.filter { $0.originalOwner != me || $0.transformed }.count
        var attacks: [Combat.Attack] = [], seen = Set<Int>()
        let walls = Set(theirs.walls.map(\.entityID))
        // Trading or preparing a card is another entry, which may be legal when playing it isn't.
        let illegal = Set(options.filter { !$0.isLegal }.map(\.id))
        func rank(_ option: Option) -> Int { option.targets.count + (option.targets.contains(other.id) ? 100 : 0) }
        for option in options.sorted(by: { rank($0) > rank($1) }) where option.isLegal && seen.insert(option.id).inserted {
            guard let e = entities[option.id], e.controller == me else { continue }
            let hits = option.targets.contains(other.id), targets = option.targets.intersection(walls).sorted()
            let mayHit = !theirs.immune && e.numbers["CANNOT_ATTACK_HEROES"] != 1
            if e.zone == "HAND" || e.zone == "PLAY" && e.kind == "HERO_POWER" {
                let card = visibleCard(e.cardID), cost = e.numbers["COST", default: 0] // free cards come without one
                // Some take health (1), armor (2) or corpses (3) instead of mana. How far those go isn't clear.
                guard hits || !targets.isEmpty || !illegal.contains(e.id), cost <= result.mana,
                      e.numbers["CARD_ALTERNATE_COST", default: 0] == 0 else { continue }
                var strike: Combat.Attack?
                if e.zone == "HAND", e.kind == "MINION", e.numbers["CANT_ATTACK"] != 1 {
                    let charges = e.numbers["CHARGE"] == 1 && mayHit
                    if charges || !walls.isEmpty && (e.numbers["RUSH"] == 1 || e.numbers["CHARGE"] == 1) { strike = attack(e, swings: 1) }
                    strike?.hitsHero = charges
                    strike?.waits = !walls.isEmpty
                    strike?.targets = walls.sorted()
                }
                result.moves.append(Combat.Move(entityID: e.id, card: card, kind: e.kind, cost: cost, hitsHero: hits,
                                                spellDamage: max(0, e.numbers["CURRENT_SPELLPOWER_BASE"] ?? 0),
                                                strike: strike, counter: e.numbers["TAG_SCRIPT_DATA_NUM_1"] ?? 0, targets: targets,
                                                hitsMinion: option.targets.contains { entities[$0]?.kind == "MINION" && entities[$0]?.controller == 3 - me }))
            } else if e.zone == "PLAY", e.kind == "MINION" || e.kind == "HERO", var attack = attack(e, swings: swings(e)) {
                // With a taunt in the way, the game names all that can be attacked. If those
                // aren't the ones we know of, better leave this attacker out of it.
                guard hits || !walls.isEmpty && option.targets == walls else { continue }
                attack.waits = !hits
                attack.targets = targets
                // Whoever has just come and has Rush isn't held up by the taunt alone.
                attack.hitsHero = hits || mayHit && option.behind.contains(other.id)
                    && (e.kind == "HERO" || e.arrived < round || e.numbers["CHARGE"] == 1)
                attacks.append(attack)
            }
        }
        result.attacks = attacks
        result.moves += joined(result.moves)
        return result
    }

    /// Cards that were split when we got them, and become whole again once everything between the halves was played.
    /// The new card takes along what either half was given, but costs as much as one of them.
    private func joined(_ moves: [Combat.Move]) -> [Combat.Move] {
        let hand = entities.values.filter { $0.controller == me && $0.zone == "HAND" }
        guard hand.contains(where: { $0.numbers["SHATTERED"] == 1 }), hand.allSatisfy({ $0.position > 0 }) else { return [] }
        let row = hand.sorted { $0.position < $1.position }
        var known = Dictionary(moves.map { ($0.entityID, $0) }, uniquingKeysWith: { old, _ in old }), new: [(span: ClosedRange<Int>, move: Combat.Move)] = []
        let pairs = row.indices.flatMap { i in row.indices.filter { $0 > i && isPair(row[i], row[$0]) }.map { i...$0 } }
        for pair in pairs.sorted(by: { $0.count < $1.count }) {
            guard let whole = whole(of: row[pair.lowerBound]), let left = known[row[pair.lowerBound].id], let right = known[row[pair.upperBound].id] else { continue }
            // Another one in between is put together first.
            let inner = new.filter { $0.span.lowerBound > pair.lowerBound && $0.span.upperBound < pair.upperBound }
            let outermost = inner.filter { one in !inner.contains { $0.span.count > one.span.count && $0.span.contains(one.span.lowerBound) } }
            var between = outermost.map(\.move.entityID)
            between += outermost.flatMap { $0.move.between ?? [] }
            let covered = Set(outermost.flatMap { Array($0.span) })
            between += row.indices.filter { $0 > pair.lowerBound && $0 < pair.upperBound && !covered.contains($0) }.map { row[$0].id }
            guard between.allSatisfy({ known[$0] != nil }) else { continue }
            let move = Combat.Move(entityID: -left.entityID, card: whole, kind: left.kind, cost: max(left.cost, right.cost), hitsHero: left.hitsHero || right.hitsHero,
                                   spellDamage: left.spellDamage + right.spellDamage, strike: nil, counter: 0,
                                   targets: Set(left.targets + right.targets).sorted(), halves: [left.entityID, right.entityID], between: between)
            known[move.entityID] = move
            new.append((pair, move))
        }
        return new.map(\.move)
    }
    private func whole(of e: Entity) -> Card? {
        guard e.numbers["SHATTERED"] == 1, let card = catalog.card(dbfId: e.numbers["TAG_SCRIPT_DATA_NUM_3"] ?? 0), card.id != e.cardID else { return nil }
        return card
    }
    /// They came from the same card.
    private func isPair(_ a: Entity, _ b: Entity) -> Bool {
        guard let maker = a.numbers["CREATOR"], maker > 0, maker == b.numbers["CREATOR"], a.cardID != b.cardID else { return false }
        return whole(of: a) != nil && whole(of: a) == whole(of: b)
    }

    private func side(_ hero: Entity) -> Combat.Side? {
        guard let health = hero.numbers["HEALTH"], health > 0 else { return nil }
        let all = entities.values.filter { $0.controller == hero.controller }
        let there = all.filter { $0.zone == "PLAY" && !$0.cardID.isEmpty && $0.numbers["SILENCED"] != 1 && $0.kind != "PLAYER" }
        let minions = board(hero.controller).filter { $0.kind == "MINION" && !$0.dormant }.sorted { $0.id < $1.id }
        // Nobody has to get past a taunt that can't be attacked.
        func hides(_ e: Entity) -> Bool { e.numbers["STEALTH"] == 1 || e.numbers["IMMUNE"] == 1 }
        let taunts = minions.filter { $0.numbers["TAUNT"] == 1 }, walls = taunts.filter { !hides($0) }.map(wall)
        let others = Set(there.filter { $0.kind == "MINION" }.map(\.cardID)).subtracting(walls.map(\.card.id))
        return Combat.Side(health: health - (hero.numbers["DAMAGE"] ?? 0) + (hero.numbers["ARMOR"] ?? 0),
                           immune: hero.numbers["IMMUNE"] == 1, shielded: hero.numbers["DIVINE_SHIELD"] == 1,
                           secrets: all.filter { $0.zone == "SECRET" && $0.isSecret }.count, taunt: !walls.isEmpty,
                           inPlay: Set(there.map(\.cardID)).sorted(), walls: walls, lurks: taunts.contains(where: hides), minions: minions.count,
                           others: others.sorted())
    }

    private func wall(_ e: Entity) -> Combat.Wall {
        Combat.Wall(entityID: e.id, card: visibleCard(e.cardID), attack: e.numbers["ATK"] ?? 0,
                    health: (e.numbers["HEALTH"] ?? 0) - (e.numbers["DAMAGE"] ?? 0), shielded: e.numbers["DIVINE_SHIELD"] == 1,
                    reborn: e.numbers["REBORN"] == 1, lifesteal: e.numbers["LIFESTEAL"] == 1, isDeadly: isDeadly(e),
                    rattles: e.numbers["DEATHRATTLE"] == 1)
    }

    private func isDeadly(_ e: Entity) -> Bool { e.numbers["POISONOUS"] == 1 || e.numbers["VENOMOUS"] == 1 }

    /// How often it can still attack in this turn, leaving aside whether it may.
    private func swings(_ e: Entity) -> Int {
        // Mega-Windfury has the value 3.
        1 + windfury(e) + (e.numbers["EXTRA_ATTACKS_THIS_TURN"] ?? 0) - (e.numbers["NUM_ATTACKS_THIS_TURN"] ?? 0)
    }

    /// The opponent's weapon counts as well: it may be put away, and too little would hide a danger.
    private func windfury(_ e: Entity) -> Int {
        let own = e.numbers["WINDFURY"] ?? 0
        return e.kind == "HERO" && e.controller != me ? max(own, weapon(e.controller)?.numbers["WINDFURY"] ?? 0) : own
    }

    private func weapon(_ side: Int) -> Entity? {
        entities.values.first { $0.zone == "PLAY" && $0.kind == "WEAPON" && $0.controller == side }
    }

    private func attack(_ e: Entity, swings: Int) -> Combat.Attack? {
        var damage = e.numbers["ATK"] ?? 0, times = swings, card = e.cardID
        if e.kind == "HERO", let weapon = weapon(e.controller) {
            // Outside its owner's turn, a weapon is put away and doesn't show in the hero's attack.
            if weapon.numbers["EXHAUSTED"] == 1 { damage += weapon.numbers["ATK"] ?? 0 }
            times = min(times, (weapon.numbers["HEALTH"] ?? 0) - (weapon.numbers["DAMAGE"] ?? 0))
            card = weapon.cardID
        }
        guard damage > 0, times > 0 else { return nil }
        return Combat.Attack(entityID: e.id, card: visibleCard(card), damage: damage, times: times, isHero: e.kind == "HERO",
                             life: (e.numbers["HEALTH"] ?? 0) - (e.numbers["DAMAGE"] ?? 0),
                             isDeadly: isDeadly(e), rattles: e.numbers["DEATHRATTLE"] == 1)
    }

    /// In their own turn, only those who can still attack. Otherwise everyone who can in the next one.
    private func threat(from hero: Entity) -> [Combat.Attack] {
        let now = acting == hero.controller
        return (board(hero.controller) + [hero]).sorted { $0.id < $1.id }.compactMap { e in
            guard e.kind != "LOCATION", !e.dormant, e.numbers["FROZEN"] != 1, e.numbers["CANT_ATTACK"] != 1,
                  e.numbers["CANNOT_ATTACK_HEROES"] != 1 else { return nil }
            if !now { return attack(e, swings: 1 + windfury(e)) }
            guard e.kind == "HERO" || e.arrived < round || e.numbers["CHARGE"] == 1, e.numbers["EXHAUSTED"] != 1 else { return nil }
            return attack(e, swings: swings(e))
        }
    }

    /// Everything on the table, for as long as we can act.
    private func position() -> Position? {
        guard me != 0, acting != 0 else { return nil }
        let pieces = entities.values.map { e in
            Piece(id: e.id, cardID: e.cardID, side: e.controller, zone: e.zone, kind: playerEntity[e.id] == nil ? e.kind : "PLAYER", place: e.position,
                  arrived: e.arrived, isDormant: e.dormant, numbers: e.numbers)
        }
        // The list is out of date from the moment that something happens until the next one.
        let moves = isSettled ? options.map { all in
            Dictionary(all.filter(\.isLegal).map { ($0.id, $0.targets) }, uniquingKeysWith: { $0.union($1) })
        } : nil
        return Position(pieces, me: me, round: round, isAhead: acting != me, played: cardsThisTurn, options: moves, offers: offers,
                        whole: { [catalog] in catalog.card(dbfId: $0) }, card: visibleCard)
    }

    private func visibleCard(_ cid: String) -> Card {
        catalog.card(id: cid) ?? Card(id: cid, dbfId: 0, name: cid, cost: 0, cardClass: "", type: "")
    }

    private func originalCard(_ cid: String, in deck: Deck) -> Card? {
        guard !cid.isEmpty else { return nil }
        if let card = catalog.card(id: cid), deck.cards[card] != nil { return card }
        let alternate = cid.hasPrefix("CORE_") ? String(cid.dropFirst(5)) : "CORE_" + cid
        if let card = catalog.card(id: alternate), deck.cards[card] != nil { return card }
        if deck.unlisted > 0, catalog.card(id: cid) == nil { return .unlisted }
        return nil
    }

    func snapshot() -> MatchSnapshot {
        var s = state
        s.trackedDraws = draws
        s.remaining = deck?.cards ?? [:]
        guard me != 0 else { return s }
        if let id = heroEntity[3 - me] { s.opponentClass = entities[id]?.heroClass ?? "" }
        if let id = heroEntity[me], let own = entities[id]?.heroClass, !own.isEmpty { s.ownClass = own }
        s.ownPlays = ownPlays
        let shown = firstShown.compactMap { entities[$0] }.filter { $0.originalOwner == 3 - me && !$0.originalID.isEmpty }.map { visibleCard($0.originalID) }
        if !shown.isEmpty { s.shownFirst = shown }
        s.theirFirstCount = firstCounts[3 - me]
        if s.outcome == .playing { (s.clock, s.combat, s.position) = (clock, combat(), position()) }
        let up = secrets(s.opponentClass)
        if !up.isEmpty { s.secrets = up }
        // A new card enters on the right, sometimes before its position is known.
        s.hand = entities.values.filter { $0.controller == me && $0.zone == "HAND" && !$0.cardID.isEmpty }
            .sorted { ($0.position == 0 ? .max : $0.position, $0.id) < ($1.position == 0 ? .max : $1.position, $1.id) }.map(cardInHand)
        s.plays = plays.compactMap { play in play.card.map { SeenPlay(card: $0, turn: play.turn, created: play.created ? true : nil) } }
        var unconfirmed = 0
        var additions: [Card: Int] = [:]
        var initialCount = 0
        for e in entities.values {
            let ours = e.controller == me
            let stillHere = ours && e.zone == "DECK"
            if e.zone == "HAND" {
                if ours { s.myHandCount += 1 }
                else if e.controller == 3 - me { s.theirHandCount += 1 }
            } else if e.zone == "DECK" {
                if ours { s.myDeckCount += 1 }
                else if e.controller == 3 - me { s.theirDeckCount += 1 }
            }

            if e.originalOwner == me, let deck {
                initialCount += 1
                // Returning an original card reverses the removal automatically.
                if stillHere && !e.transformed { continue }
                if let card = originalCard(e.originalID, in: deck), let n = s.remaining[card], n > 0 {
                    s.remaining[card] = n - 1
                } else { unconfirmed += 1 }
            }
            // Only generated, stolen or transformed cards actually shuffled into
            // our deck increase its size. Their later play cannot debit it again.
            if stillHere {
                if let card = catalog.card(id: e.cardID) { additions[card, default: 0] += 1 }
                else { s.unknown += 1 }
            }
        }
        s.remaining = s.remaining.filter { $0.value > 0 }
        s.remaining.merge(additions, uniquingKeysWith: +)
        if s.warning == nil {
            if let deck, started, initialCount != deck.cards.values.reduce(0, +) {
                s.warning = "套牌数量不匹配，余牌仅供参考"
            } else if unconfirmed > 0 {
                s.warning = "移出牌未确认，余牌仅供参考"
            }
        }
        return s
    }
}

// MARK: What lies on the table

/// Something in the log, with the numbers that a position is made of.
struct Piece {
    let id: Int
    let cardID: String
    let side: Int
    let zone: String
    let kind: String // MINION, PLAYER
    let place: Int // from left to right
    let arrived: Int // the round in which it took its present place on the board
    let isDormant: Bool
    let numbers: [String: Int]

    /// Every tag that is read here. The engine has to keep these.
    static let counted: Set<String> = [
        "ATK", "HEALTH", "DAMAGE", "ARMOR", "COST", "CARD_ALTERNATE_COST", "EXHAUSTED", "CURRENT_SPELLPOWER_BASE",
        "TAUNT", "DIVINE_SHIELD", "WINDFURY", "STEALTH", "IMMUNE", "ELUSIVE", "POISONOUS", "LIFESTEAL", "REBORN", "FROZEN", "SILENCED",
        "RUSH", "CHARGE", "CANT_ATTACK", "CANNOT_ATTACK_HEROES", "EXTRA_ATTACKS_THIS_TURN", "NUM_ATTACKS_THIS_TURN",
        "LITERALLY_UNPLAYABLE", "ATTACHED", "RESOURCES", "TEMP_RESOURCES", "RESOURCES_USED", "MAXRESOURCES", "MAXHANDSIZE", "OVERLOAD_OWED", "CORPSES",
        "NUM_OPTIONS_PLAYED_THIS_TURN", "LOCATION_ACTION_COOLDOWN", "CREATOR", "TAG_SCRIPT_DATA_NUM_1", "TAG_SCRIPT_DATA_NUM_2",
        "SHATTERED", "TAG_SCRIPT_DATA_NUM_3", "QUEST_PROGRESS", "QUEST_PROGRESS_TOTAL", "QUEST_REWARD_DATABASE_ID"
    ]
    subscript(_ tag: String) -> Int { numbers[tag] ?? 0 }
}

/// Something that we can choose from, as the log lists it.
struct Offer {
    let number: Int
    let id: Int // the game uses it again after a rewind
    let isTarget: Bool
    var source = 0
    var options: [(id: Int, cardID: String)] = []
    var taken: [Int]? // empty between two lines of the log
}

extension Position {
    /// `round` counts the turns of both players, and `played` our cards in this turn. `options` is the
    /// game's own list of what we can use now, with the targets. Nil until it was printed.
    ///
    /// `isAhead` is for the opponent's turn. Then this tells how our next one will begin if they do nothing
    /// more: with new crystals, all minions rested and the hero power ready. The card that we draw is missing.
    init?(_ pieces: [Piece], me: Int, round: Int, isAhead: Bool = false, played: Int, options: [Int: Set<Int>]?, offers: [Offer] = [],
          whole: (Int) -> Card? = { _ in nil }, card: (String) -> Card) {
        self.isAhead = isAhead
        turn = (round + (isAhead ? 2 : 1)) / 2
        let options = isAhead ? nil : options
        let known = Dictionary(pieces.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        let extras = pieces.filter { $0.kind == "ENCHANTMENT" && $0.zone == "PLAY" && !$0.cardID.isEmpty }.sorted { $0.id < $1.id }
        func effects(on ids: [Int]) -> [Effect] {
            extras.filter { ids.contains($0["ATTACHED"]) && $0.cardID != Self.discount && !Self.locks.contains($0.cardID) }.map { e in
                let source = known[e["CREATOR"]].flatMap { $0.cardID.isEmpty || $0.id == e.id ? nil : $0 }
                return Effect(card: card(e.cardID), source: source.map { card($0.cardID) },
                              isFromBoard: source.map { $0.zone == "PLAY" && ["MINION", "LOCATION", "WEAPON"].contains($0.kind) } ?? false)
            }
        }
        let hasPrey = pieces.contains { $0.side == 3 - me && $0.zone == "PLAY" && $0.kind == "MINION" && !$0.isDormant && $0["STEALTH"] != 1 }
        /// Outside its owner's turn, a weapon is put away and doesn't show in the hero's attack.
        func strength(_ e: Piece) -> Int {
            guard isAhead, e.side == me, e.kind == "HERO", let weapon = pieces.first(where: { $0.side == me && $0.zone == "PLAY" && $0.kind == "WEAPON" }),
                  weapon["EXHAUSTED"] == 1 else { return e["ATK"] }
            return e["ATK"] + weapon["ATK"]
        }
        func attacks(_ e: Piece) -> Bool {
            if isAhead, e.side == me { return strength(e) > 0 && !e.isDormant && e["FROZEN"] != 1 && e["CANT_ATTACK"] != 1 }
            // The game knows better, so this rule only counts until it has listed our moves.
            if let options, e.side == me { return options[e.id]?.isEmpty == false }
            let swings = 1 + e["WINDFURY"] + e["EXTRA_ATTACKS_THIS_TURN"] - e["NUM_ATTACKS_THIS_TURN"]
            let isNew = e.kind == "MINION" && e.arrived == round && e["CHARGE"] != 1 && (e["RUSH"] != 1 || !hasPrey)
            return e["ATK"] > 0 && swings > 0 && !isNew && !e.isDormant && e["FROZEN"] != 1 && e["CANT_ATTACK"] != 1 && e["EXHAUSTED"] != 1
        }
        /// Whoever could have attacked in a turn thaws as that turn ends. By our next turn, that goes for theirs, but not yet for ours.
        func marks(_ e: Piece) -> [String] {
            let all = Self.marks(e)
            guard isAhead, e.side != me, e["FROZEN"] == 1 else { return all }
            let isNew = e.kind == "MINION" && e.arrived == round
            let state = isNew && e["CHARGE"] != 1 ? Self.frozen : !isNew && e["NUM_ATTACKS_THIS_TURN"] == 0 ? Self.thawing : Self.maybeFrozen
            return all.map { $0 == Self.frozen ? state : $0 }
        }
        func unit(_ e: Piece) -> Unit {
            let isLocation = e.kind == "LOCATION"
            // Locations rest for one of our turns.
            let isUsable = isAhead ? e["LOCATION_ACTION_COOLDOWN"] == 0 : options.map { $0[e.id] != nil } ?? (e["EXHAUSTED"] != 1)
            return Unit(entityID: e.id, card: card(e.cardID), isLocation: isLocation, attack: e["ATK"], health: e["HEALTH"] - e["DAMAGE"],
                        marks: marks(e), isSilenced: e["SILENCED"] == 1, isReady: isLocation ? isUsable : attacks(e),
                        onlyMinions: e["CANNOT_ATTACK_HEROES"] == 1 || !isAhead && e.arrived == round && e["RUSH"] == 1 && e["CHARGE"] != 1,
                        effects: effects(on: [e.id]))
        }
        func side(_ player: Int) -> Side? {
            let all = pieces.filter { $0.side == player }, inPlay = all.filter { $0.zone == "PLAY" }
            guard let hero = inPlay.filter({ $0.kind == "HERO" }).max(by: { $0.id < $1.id }), hero["HEALTH"] > 0 else { return nil }
            let purse = all.first { $0.kind == "PLAYER" }
            let most = purse.map { $0["MAXRESOURCES"] }.flatMap { $0 > 0 ? $0 : nil } ?? 10
            let weapon = inPlay.first { $0.kind == "WEAPON" }
            let isNext = isAhead && player == me, crystals = purse?["RESOURCES"] ?? 0
            let secrets = all.filter { $0.zone == "SECRET" }.sorted { $0.id < $1.id }
            let quests = secrets.map { $0["QUEST_PROGRESS_TOTAL"] > 0 ? Quest(done: $0["QUEST_PROGRESS"], total: $0["QUEST_PROGRESS_TOTAL"], reward: whole($0["QUEST_REWARD_DATABASE_ID"])) : nil }
            return Side(
                health: hero["HEALTH"] - hero["DAMAGE"] + hero["ARMOR"], marks: marks(hero), attack: strength(hero), isReady: attacks(hero),
                // What is overloaded now only counts for the turn that comes first.
                nextMana: isNext ? min(most, crystals + 2) : max(0, min(most, crystals + 1) - (purse?["OVERLOAD_OWED"] ?? 0)),
                powers: inPlay.filter { $0.kind == "HERO_POWER" }.sorted { $0.id < $1.id }.map { Power(card: card($0.cardID), cost: $0["COST"], isUsed: !isNext && $0["EXHAUSTED"] == 1) },
                weapon: weapon.map { Weapon(card: card($0.cardID), attack: $0["ATK"], durability: $0["HEALTH"] - $0["DAMAGE"]) },
                board: inPlay.filter { $0.kind == "MINION" || $0.kind == "LOCATION" }.sorted { ($0.place, $0.id) < ($1.place, $1.id) }.map(unit),
                secrets: secrets.map { $0.cardID.isEmpty ? nil : card($0.cardID) },
                effects: effects(on: [hero.id] + (purse.map { [$0.id] } ?? [])),
                quests: quests.contains { $0 != nil } ? quests : nil)
        }
        guard let mine = side(me), let theirs = side(3 - me), let purse = pieces.first(where: { $0.kind == "PLAYER" && $0.side == me }),
              purse.numbers["RESOURCES"] != nil else { return nil }
        self.mine = mine
        self.theirs = theirs
        // Crystals locked by Overload are among the used ones.
        mana = isAhead ? max(0, min(purse["MAXRESOURCES"] > 0 ? purse["MAXRESOURCES"] : 10, purse["RESOURCES"] + 1) - purse["OVERLOAD_OWED"])
            : max(0, purse["RESOURCES"] + purse["TEMP_RESOURCES"] - purse["RESOURCES_USED"])
        spellDamage = max(0, purse["CURRENT_SPELLPOWER_BASE"])
        corpses = purse["CORPSES"]
        // Mug's hero power takes effect as our turn begins, from the third one on. Without a minion, the last discount is still there.
        let hasDiscount = extras.contains { $0.side == me && $0.cardID == Self.discount }
        let isDue = isAhead && !hasDiscount && turn >= 3 && pieces.contains { $0.side == me && $0.zone == "PLAY" && $0.cardID == Self.mug }
        func half(_ e: Piece, _ cardID: String) -> Half? {
            guard e["SHATTERED"] == 1, let whole = whole(e["TAG_SCRIPT_DATA_NUM_3"]), whole.id != cardID else { return nil }
            let other = pieces.first {
                $0.side == me && $0.zone == "HAND" && $0.id != e.id && $0["SHATTERED"] == 1 && $0["CREATOR"] == e["CREATOR"]
                    && $0["TAG_SCRIPT_DATA_NUM_3"] == whole.dbfId && $0.cardID != cardID
            }
            return Half(whole: whole, other: e.zone == "HAND" ? other?.id : nil)
        }
        func held(_ e: Piece, _ cardID: String) -> Held {
            let lock = e["LITERALLY_UNPLAYABLE"] == 1 ? extras.last { $0["ATTACHED"] == e.id && Self.locks.contains($0.cardID) } : nil
            // Free cards come without a cost.
            let cost = e["COST"] - (isDue && e.kind == "MINION" && e.zone == "HAND" ? 2 : 0)
            return Held(entityID: e.id, card: card(cardID), kind: e.kind, cost: max(0, cost), price: e["CARD_ALTERNATE_COST"],
                        attack: e["ATK"], health: e["HEALTH"] - (e.zone == "PLAY" ? e["DAMAGE"] : 0), spellDamage: max(0, e["CURRENT_SPELLPOWER_BASE"]),
                        isLocked: e["LITERALLY_UNPLAYABLE"] == 1, lock: lock.map { card($0.cardID) },
                        counter: e["TAG_SCRIPT_DATA_NUM_1"], effects: effects(on: [e.id]), half: half(e, cardID), second: e.numbers["TAG_SCRIPT_DATA_NUM_2"])
        }
        // A new card enters on the right, sometimes before its position is known.
        hand = pieces.filter { $0.side == me && $0.zone == "HAND" && !$0.cardID.isEmpty }
            .sorted { ($0.place == 0 ? .max : $0.place, $0.id) < ($1.place == 0 ? .max : $1.place, $1.id) }.map { held($0, $0.cardID) }
        // Without knowing all of them, nobody can say which one is best.
        let chosen = offers.compactMap { offer -> Choice? in
            let all = offer.options.compactMap { option in known[option.id].map { (piece: $0, cardID: option.cardID) } }
            guard all.count == offer.options.count, all.count > 1, all.allSatisfy({ !$0.cardID.isEmpty }) else { return nil }
            return Choice(id: offer.number, source: known[offer.source].flatMap { $0.cardID.isEmpty ? nil : card($0.cardID) }, isTarget: offer.isTarget,
                          options: all.map { held($0.piece, $0.cardID) }, foes: all.filter { $0.piece.side != me }.map(\.piece.id), taken: offer.taken)
        }
        choices = chosen.isEmpty ? nil : chosen
        handLimit = purse["MAXHANDSIZE"] > 0 ? purse["MAXHANDSIZE"] : nil
        isFirstMinionCheaper = isDue || hasDiscount
        hasActed = !isAhead && (played > 0 || purse["NUM_OPTIONS_PLAYED_THIS_TURN"] > 0 || mine.powers.contains(where: \.isUsed) || pieces.contains { $0.side == me && $0.zone == "PLAY" && $0["NUM_ATTACKS_THIS_TURN"] > 0 })
    }

    /// Mug's hero power, for as long as this turn's first minion is still to come.
    private static let mug = "JAIL_800hp1", discount = "JAIL_800hp1e"
    /// 低级安保 until another card is played, 正在预备 for this turn.
    private static let locks: Set<String> = ["JAIL_987e", "JAIL_907e02"]

    /// The last one is for a case that no log has shown yet: frozen after an attack in the same turn.
    static let frozen = "冻结", thawing = "冻结到对手这回合结束", maybeFrozen = "现在冻结，轮到玩家时可能已解冻"
    private static func marks(_ e: Piece) -> [String] {
        [("TAUNT", "嘲讽"), ("DIVINE_SHIELD", "圣盾"), ("STEALTH", "潜行"), ("IMMUNE", "免疫"), ("ELUSIVE", "扰魔"), ("POISONOUS", "剧毒"),
         ("LIFESTEAL", "吸血"), ("REBORN", "复生"), ("FROZEN", frozen)].filter { e[$0.0] == 1 }.map(\.1)
            + (e["WINDFURY"] == 0 ? [] : [e["WINDFURY"] == 3 ? "超级风怒" : "风怒"]) + (e.isDormant ? ["休眠"] : [])
    }
}

private extension Substring {
    func after(_ marker: String) -> Substring? {
        guard let range = range(of: marker, options: .literal) else { return nil }
        return self[range.upperBound...]
    }

    func number(_ marker: String) -> Int? {
        guard let value = after(marker) else { return nil }
        return Int(value.prefix { $0.isNumber })
    }

    var entityNumber: Int? { first == "[" ? number(" id=") : Int(self) }

    func token(_ marker: String) -> String? {
        guard let value = after(marker) else { return nil }
        let word = value.prefix { $0 != " " && $0 != "]" }
        return word.isEmpty ? nil : String(word)
    }
}
