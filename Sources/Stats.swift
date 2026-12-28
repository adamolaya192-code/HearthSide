import Foundation

enum HeroClass {
    /// In the order the game lists them.
    static let all: [(id: String, name: String)] = [
        ("DEATHKNIGHT","死亡骑士"), ("DEMONHUNTER","恶魔猎手"), ("DRUID","德鲁伊"), ("HUNTER","猎人"),
        ("MAGE","法师"), ("PALADIN","圣骑士"), ("PRIEST","牧师"), ("ROGUE","潜行者"),
        ("SHAMAN","萨满祭司"), ("WARLOCK","术士"), ("WARRIOR","战士")
    ]
    static func name(_ id: String) -> String? { all.first { $0.id == id }?.name }
    static func rank(_ id: String) -> Int { all.firstIndex { $0.id == id } ?? all.count }
}

extension Deck {
    /// The code's hero can be a skin, so rely on the cards. Multi-class cards
    /// name one class only; the deck's own class is always the most common.
    var heroClass: String {
        var votes: [String: Int] = [:]
        for (card, n) in cards where HeroClass.name(card.cardClass) != nil { votes[card.cardClass, default: 0] += n }
        return votes.max { ($0.value, HeroClass.rank($1.key)) < ($1.value, HeroClass.rank($0.key)) }?.key ?? ""
    }
}

struct Tally: Equatable {
    var wins = 0, losses = 0, ties = 0
    var games: Int { wins + losses + ties }
    var rate: Double? { games == 0 ? nil : Double(wins) / Double(games) }
    /// One or two games say little about a matchup, whatever the percentage.
    var isSmall: Bool { games < 5 }

    mutating func add(_ outcome: MatchOutcome) {
        switch outcome {
        case .won: wins += 1
        case .lost: losses += 1
        case .tied: ties += 1
        case .playing, .incomplete: break
        }
    }
}

/// Standard ladder results. Games without a confirmed result are only counted.
struct Stats {
    /// Two classes may use the same deck name. Changing cards keeps the deck.
    struct DeckID: Hashable {
        let name: String
        let heroClass: String
        static let unknown = DeckID(name: "", heroClass: "")
    }
    struct DeckRow: Identifiable {
        let id: DeckID
        var tally = Tally()
        var versions = Set<[Card: Int]>()
        var last: Date
    }
    struct ClassRow: Identifiable {
        let id: String
        var tally = Tally()
    }

    private(set) var total = Tally()
    private(set) var unfinished = 0
    /// Most recently played first. Unrecognised decks come last.
    private(set) var decks: [DeckRow] = []
    private var games: [(deck: DeckID, opponent: String, outcome: MatchOutcome)] = []

    init(_ records: [GameRecord]) {
        var rows: [DeckID: DeckRow] = [:]
        for game in records {
            guard game.data.outcome.isFinal else { unfinished += 1; continue }
            let id = game.deck.map { DeckID(name: $0.name, heroClass: $0.heroClass) } ?? .unknown
            total.add(game.data.outcome)
            games.append((id, game.data.opponentClass, game.data.outcome))
            var row = rows[id] ?? DeckRow(id: id, last: game.time)
            row.tally.add(game.data.outcome)
            if let deck = game.deck { row.versions.insert(deck.cards) }
            row.last = max(row.last, game.time)
            rows[id] = row
        }
        decks = rows.values.sorted {
            if ($0.id == .unknown) != ($1.id == .unknown) { return $1.id == .unknown }
            return $0.last == $1.last ? $0.id.name < $1.id.name : $0.last > $1.last
        }
    }

    /// The record of the deck in use. One that wasn't recognised has none of its own.
    func tally(of deck: Deck?) -> Tally {
        guard let deck else { return total }
        return decks.first { $0.id == DeckID(name: deck.name, heroClass: deck.heroClass) }?.tally ?? Tally()
    }

    /// Empty until the opponent's class is known.
    func tally(of deck: Deck?, against opponent: String) -> Tally {
        opponent.isEmpty ? Tally() : classes(deck.map { DeckID(name: $0.name, heroClass: $0.heroClass) }).first { $0.id == opponent }?.tally ?? Tally()
    }

    /// Results against each class met so far, for one deck or for all of them.
    func classes(_ deck: DeckID?) -> [ClassRow] {
        var rows: [String: ClassRow] = [:]
        for game in games where deck == nil || game.deck == deck {
            rows[game.opponent, default: ClassRow(id: game.opponent)].tally.add(game.outcome)
        }
        return rows.values.sorted {
            $0.tally.games == $1.tally.games ? (HeroClass.rank($0.id), $0.id) < (HeroClass.rank($1.id), $1.id)
                : $0.tally.games > $1.tally.games
        }
    }
}
