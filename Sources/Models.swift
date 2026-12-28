import Foundation

struct Card: Hashable, Codable {
    let id: String
    let dbfId: Int
    let name: String
    let cost: Int
    let cardClass: String // e.g. SHAMAN
    let type: String // e.g. HERO

    /// Stands for every deck entry that the card table doesn't know yet. The log
    /// never links a new card's ID to its deck code number, so count them together.
    static let unlisted = Card(id: "", dbfId: 0, name: "未收录的新卡", cost: 0, cardClass: "", type: "")
}

struct Deck: Codable {
    let name: String
    let code: String
    let cards: [Card: Int] // main deck
    var unlisted: Int { cards[.unlisted] ?? 0 }
}

struct QueuedDeck {
    let name: String
    let code: String
}

enum LogEvent {
    case reset // file replaced / restarted within session
    case start(time: Date, deck: QueuedDeck?) // immediately before CREATE_GAME
    case line(String) // includes CREATE_GAME and truncation line
}

enum MatchOutcome: String, Codable {
    case playing, won, lost, tied, incomplete
}

struct SeenPlay: Equatable, Codable {
    let card: Card
    let turn: Int // 1-based player's turn
    /// True when the card wasn't in the opponent's starting deck. Nil means it
    /// was, or that the match was saved before 1.5.
    var created: Bool? = nil
}

struct Draw: Equatable, Codable {
    let card: Card
    let turn: Int
    let entityID: Int
}

/// How long the turn being played may last. The log gives times of day only.
struct TurnClock: Equatable, Codable {
    let mine: Bool
    let start: TimeInterval // seconds after midnight
    let length: TimeInterval // the limit, plus animations that the turn before left over

    /// When the time is up, for a turn that began within the last twelve hours.
    func end(near now: Date, calendar: Calendar = .current) -> Date {
        let whole = Int(start)
        let begin = calendar.date(bySettingHour: whole / 3600 % 24, minute: whole / 60 % 60, second: whole % 60, of: now) ?? now
        let late = begin.timeIntervalSince(now) > 12 * 3600 // it began before midnight
        return begin.addingTimeInterval(start - Double(whole) + length - (late ? 24 * 3600 : 0))
    }
}

/// Something done in our turn that sets off a kind of secret.
enum SecretCue: String, Codable, CaseIterable {
    case minion // played one, and it stayed on the board
    case spell
    case attackedHero
    case attackedMinion
    case minionAttacked // one of ours did
    case thirdCard
    case lateDeath // their minion died in the turn after they played it
    case turnEnd
}

/// A cue that a secret let pass, with what else some secrets need.
struct QuietCue: Hashable, Codable {
    let cue: SecretCue
    let room: Bool // for another minion on their side
    let prey: Bool // one of our minions was there throughout
}

/// A secret of the opponent, as far as it is known.
struct HiddenSecret: Equatable, Codable {
    let entityID: Int
    let heroClass: String // of the card. The opponent's, unless the log says otherwise.
    var card: Card? = nil // revealed, and then hidden again by a rewind
    var quiet: Set<QuietCue> = []
    var others: Set<String> = [] // IDs of secrets that were up at the same time
}

/// What the two sides could do to each other's hero at this moment. Only facts
/// from the log. `Lethal` reads the card texts and adds everything up.
struct Combat: Equatable, Codable {
    struct Attack: Equatable, Codable {
        let entityID: Int
        let card: Card
        let damage: Int // of one hit
        let times: Int
        var isHero = false
        var hitsHero = true // at once, or as soon as no taunt is left
        var waits = false // for the taunts to be gone
        var targets: [Int] = [] // the taunts that it can attack
        var life = 0 // of a minion
        var isDeadly = false // any damage kills a minion
        var rattles = false // has a Deathrattle, whether its own or not
    }
    /// A minion that has to be gone before anyone may attack the hero.
    struct Wall: Equatable, Codable {
        let entityID: Int
        let card: Card // `dbfId` is 0 if nothing is known about it
        let attack: Int
        let health: Int
        let shielded: Bool
        let reborn: Bool
        let lifesteal: Bool
        let isDeadly: Bool
        let rattles: Bool // has a Deathrattle, whether its own or not
    }
    /// Something that the game lets us use now: a card in hand or the hero power.
    struct Move: Equatable, Codable {
        let entityID: Int
        let card: Card
        let kind: String // MINION, which a transformed card may have become
        let cost: Int
        let hitsHero: Bool // the enemy hero is among its targets
        let spellDamage: Int // that this card has of its own
        let strike: Attack? // by a minion with Charge or Rush, right after it is played
        let counter: Int // e.g. spells to cast until it changes
        var targets: [Int] = [] // the taunts among its targets
        var hitsMinion: Bool? = nil // any of theirs is among them
        /// Only for a card that has to be put together first. Its number is made up.
        var halves: [Int]? = nil // what it consists of until then
        var between: [Int]? = nil // what has to be played before that
    }
    struct Side: Equatable, Codable {
        let health: Int // with armor
        let immune: Bool
        let shielded: Bool // the next damage does nothing
        let secrets: Int
        let taunt: Bool // stands in the way of attacks
        let inPlay: [String] // card IDs of everything with a text that counts, enchantments included
        var walls: [Wall] = []
        var lurks = false // a taunt that is hidden or immune, and might not stay so
        var minions = 0 // that can be hit at random, so the dormant ones aren't among them
        var others: [String] = [] // those of `inPlay` that are minions, but not in the way
    }
    let mine: Side
    let theirs: Side
    let isOurTurn: Bool
    let threat: [Attack] // theirs, for the turn being played or else their next one
    /// Nil until the game has listed our moves, and in the opponent's turn.
    var attacks: [Attack]? = nil
    var moves: [Move] = []
    var mana = 0
    var spellDamage = 0
    var lastingSpellDamage = 0 // the part that minions provide. The rest may be for one spell.
    var room = 0 // for more minions of ours
    var deckCount = 0
    var strangers = 0 // cards that were shuffled into our deck. Drawing one may hurt.
    /// False from the moment that something happens until the game lists the moves again.
    var isSettled = false
}

/// What lies on the table in our turn, for someone who helps with it. Only facts from
/// the log: no names of players, no deck code.
struct Position: Equatable, Codable {
    /// An enchantment, and what it came from. The table has a text for most of them.
    struct Effect: Equatable, Codable {
        let card: Card
        let source: Card?
        let isFromBoard: Bool // the source is still in play, so that its own text says the same
    }
    struct Held: Equatable, Codable {
        let entityID: Int
        let card: Card
        let kind: String // MINION, which a transformed card may have become
        var cost: Int
        let price: Int // what the cost is paid with: mana, health (1), armor (2) or corpses (3)
        let attack: Int
        let health: Int // of a weapon, its durability
        let spellDamage: Int // that this card has of its own
        let isLocked: Bool
        let lock: Card? // the enchantment that says until when
        let counter: Int // e.g. spells to cast until it changes
        let effects: [Effect] // without the lock
        var half: Half? = nil // of a card that was split when we got it
        var second: Int? = nil // another number like `counter`, which some cards have
    }
    /// Two of them become the whole card again as soon as nothing lies between them.
    struct Half: Equatable, Codable {
        let whole: Card
        let other: Int? // the other half, if that is in our hand as well
    }
    struct Unit: Equatable, Codable {
        let entityID: Int
        let card: Card
        let isLocation: Bool
        let attack: Int
        let health: Int // of a location, how often it can still be used
        let marks: [String] // 嘲讽
        let isSilenced: Bool
        let isReady: Bool // to attack, or to be used
        let onlyMinions: Bool // it can't go for the hero
        let effects: [Effect]
    }
    struct Weapon: Equatable, Codable {
        let card: Card
        let attack: Int
        let durability: Int
    }
    struct Power: Equatable, Codable {
        let card: Card
        let cost: Int
        let isUsed: Bool
    }
    struct Side: Equatable, Codable {
        let health: Int // with armor
        let marks: [String] // 免疫
        let attack: Int // of the hero
        let isReady: Bool // the hero can attack
        let nextMana: Int
        let powers: [Power] // some cards add a second one
        let weapon: Weapon?
        let board: [Unit]
        let secrets: [Card?] // quests as well. Nil is a hidden one.
        let effects: [Effect] // on the player or the hero
        var quests: [Quest?]? = nil // beside each of the secrets, how far it is
    }
    struct Quest: Equatable, Codable {
        let done: Int
        let total: Int
        let reward: Card?
    }
    /// What the game lets us choose from, for example when we discover a card.
    struct Choice: Equatable, Codable {
        let id: Int // counts all of them in this match
        let source: Card? // what made us choose
        let isTarget: Bool // among what is on the board, instead of something new
        let options: [Held] // from left to right
        let foes: [Int] // those that are the opponent's
        let taken: [Int]? // nil for as long as the game waits for us
    }
    let turn: Int // ours, which it is about
    let isAhead: Bool // it's still the opponent's turn, and this is how our next one would begin
    let mine: Side
    let theirs: Side
    var hand: [Held]
    let mana: Int
    let spellDamage: Int // for all of our spells
    let corpses: Int
    let isFirstMinionCheaper: Bool // the costs in hand include that, but only one minion gets it
    let hasActed: Bool // in this turn
    var choices: [Choice]? = nil // that we had in this turn
    var handLimit: Int? = nil // nil if the log doesn't say, which means 10

    /// Nothing else can be done before we have chosen.
    var choice: Choice? { choices?.last.flatMap { $0.taken == nil ? $0 : nil } }
    /// Whether anything is left to do before the end of the turn. A power without a cost is one that works by itself.
    var canAct: Bool {
        mine.isReady || mine.board.contains(where: \.isReady) || mine.powers.contains { !$0.isUsed && $0.cost > 0 && $0.cost <= mana }
            || hand.contains { !$0.isLocked && ($0.price != 0 || $0.cost <= mana) }
    }
}

struct MatchSnapshot: Codable {
    var remaining: [Card: Int] = [:]
    var unknown = 0 // unidentified cards in our deck
    var myDeckCount = 0
    var theirDeckCount = 0
    var myHandCount = 0
    var theirHandCount = 0
    var opponentClass = "" // e.g. MAGE
    var ownClass: String? = nil // nil before 1.7, like ownPlays
    var turn = 0 // turn pair, 1-based
    var plays: [SeenPlay] = [] // the opponent's, chronological
    var ownPlays: [SeenPlay]? = nil
    var hand: [Card]? = nil // ours, from left to right. Nil before 1.7.1.
    // Nil means the 1.0 import predates draw tracking.
    var trackedDraws: [Draw]? = nil
    var draws: [Draw] { trackedDraws ?? [] }
    var opening: [Card]? = nil
    var clock: TurnClock? = nil // only while the match is being played
    var combat: Combat? = nil // likewise
    var position: Position? = nil // likewise
    var secrets: [HiddenSecret]? = nil // the opponent's, in the order they appeared
    var shownFirst: [Card]? = nil // cards of the opponent's deck that the game showed before the first turn
    var theirFirstCount: Int? = nil // how many cards their deck had, with those of their first hand
    var outcome: MatchOutcome = .playing
    var format = "" // FT_STANDARD
    var gameType = "" // GT_RANKED
    var warning: String? = nil // concise Chinese explanation if data unreliable
}

// Catalog: init(url: URL) throws    // bundled Resources/cards.tsv, or agree on path
//   func card(id: String) -> Card?
//   func card(dbfId: Int) -> Card?
//   func decode(_ text: String, name: String? = nil) throws -> Deck
// Engine: init(catalog: Catalog, deck: Deck?)
//   func consume(_ line: String)
//   func snapshot() -> MatchSnapshot
// LogFeed: init(directory: URL)
//   func poll(_ emit: (LogEvent) -> Void) throws   // synchronous, serialized
