import Foundation

/// swiftc -swift-version 5 -O Sources/{Models,Catalog,Engine,LogFeed,Reader,Storage,Stats}.swift Tests/StatsCheck.swift -o /tmp/StatsCheck
/// /tmp/StatsCheck [Logs folder]
/// Logs are only read. The match store is a disposable folder.
@main
enum StatsCheck {
    static func check(_ ok: Bool, _ message: String, line: UInt = #line) {
        if ok { return }
        print("Failed:", message, "line", line)
        exit(1)
    }

    static func main() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let catalog = try Catalog(url: URL(fileURLWithPath: "Resources/cards.tsv"))
        let shaman = catalog.card(id: "CORE_GIL_836")!, other = catalog.card(id: "CORE_EX1_246")!
        let mage = catalog.card(id: "CORE_CS2_029")!, neutral = catalog.card(id: "CORE_CS2_120")!
        func deck(_ name: String, _ cards: [Card: Int]) -> Deck { Deck(name: name, code: "", cards: cards) }
        let first = deck("主力", [shaman: 2, neutral: 1]), changed = deck("主力", [shaman: 1, other: 1, neutral: 20])
        let namesake = deck("主力", [mage: 2])
        check(first.heroClass == "SHAMAN" && changed.heroClass == "SHAMAN" && namesake.heroClass == "MAGE", "Deck class")
        check(deck("", [neutral: 2, .unlisted: 3]).heroClass == "" && Set(HeroClass.all.map(\.id)).count == 11, "No class cards")

        let db = try History(folder: temp.appendingPathComponent("made"))
        var clock = 0.0
        func play(_ deck: Deck?, _ opponent: String, _ outcome: MatchOutcome, type: String = "GT_RANKED") throws {
            clock += 60
            var data = MatchSnapshot()
            (data.opponentClass, data.outcome, data.format, data.gameType) = (opponent, outcome, "FT_STANDARD", type)
            try db.save(Match(id: "game\(clock)", time: Date(timeIntervalSince1970: clock), deck: deck, data: data))
        }
        check(Stats(try db.ranked()).total.rate == nil && Stats([]).classes(nil).isEmpty, "Empty store")
        try play(nil, "MAGE", .won)
        try play(first, "MAGE", .won)
        try play(first, "MAGE", .lost)
        try play(namesake, "PRIEST", .lost)
        try play(changed, "PRIEST", .won)
        try play(changed, "ROGUE", .tied)
        try play(changed, "ROGUE", .incomplete)
        try play(namesake, "", .won)
        try play(first, "MAGE", .won, type: "GT_CASUAL")
        try play(first, "MAGE", .won, type: "GT_FRIENDLY")
        let made = Stats(try db.ranked())
        check(made.total == Tally(wins: 4, losses: 2, ties: 1) && made.unfinished == 1, "Totals")
        check(made.decks.map(\.id) == [.init(name: "主力", heroClass: "MAGE"), .init(name: "主力", heroClass: "SHAMAN"), .unknown], "Deck order")
        check(made.decks.map(\.tally) == [Tally(wins: 1, losses: 1), Tally(wins: 2, losses: 1, ties: 1), Tally(wins: 1)], "Deck results")
        check(made.decks.map(\.versions.count) == [1, 2, 0], "Deck versions")
        check(made.tally(of: first) == Tally(wins: 2, losses: 1, ties: 1) && made.tally(of: changed) == made.tally(of: first) &&
              made.tally(of: namesake) == Tally(wins: 1, losses: 1), "Record of the deck in use")
        check(made.tally(of: deck("新套牌", [shaman: 2])) == Tally() && made.tally(of: nil) == made.total, "Record of a new deck, and without one")
        check(made.tally(of: first, against: "MAGE") == Tally(wins: 1, losses: 1) && made.tally(of: changed, against: "ROGUE") == Tally(ties: 1) &&
              made.tally(of: namesake, against: "ROGUE") == Tally() && made.tally(of: namesake, against: "") == Tally() &&
              made.tally(of: nil, against: "MAGE") == made.classes(nil)[0].tally, "Record against one class")
        check(made.decks[1].tally.rate == 0.5 && made.decks[1].tally.isSmall && !made.total.isSmall, "Rate")
        check(made.classes(nil).map(\.id) == ["MAGE", "PRIEST", "ROGUE", ""], "Class order")
        check(made.classes(made.decks[1].id).map(\.tally) == [Tally(wins: 1, losses: 1), Tally(wins: 1), Tally(ties: 1)], "Classes of one deck")
        print("Made-up results passed")

        // The history list stops at 200 games. Statistics must not.
        for i in 0..<260 { try play(first, "WARRIOR", i % 4 == 0 ? .won : .lost) }
        let many = Stats(try db.ranked())
        check(try db.recent().count == 200 && many.total.games == 267, "Older games missing")
        check(many.classes(nil).first?.tally == Tally(wins: 65, losses: 195), "Older results")
        print("More than 200 games passed")

        guard let path = CommandLine.arguments.dropFirst().first else { return }
        let update = try Reader(cards: URL(fileURLWithPath: "Resources/cards.tsv"), logs: URL(fileURLWithPath: path),
                                folder: temp.appendingPathComponent("logs")).poll(launch: nil)
        let stats = Stats(update.ranked!), history = update.history!.filter(\.isRanked)
        check(update.history!.count < 200, "Use a smaller set of logs")
        func count(_ outcome: MatchOutcome) -> Int { history.filter { $0.data.outcome == outcome }.count }
        check(stats.total == Tally(wins: count(.won), losses: count(.lost), ties: count(.tied)) && stats.unfinished == count(.incomplete), "Differs from history")
        for rows in [stats.decks.map(\.tally), stats.classes(nil).map(\.tally)] {
            check(rows.reduce(0) { $0 + $1.wins } == stats.total.wins && rows.reduce(0) { $0 + $1.games } == stats.total.games, "Parts don't add up")
        }
        check(stats.classes(nil).allSatisfy { HeroClass.name($0.id) != nil }, "Unknown opponent class")
        print("Local logs:", stats.total, "unfinished", stats.unfinished)
        for row in stats.decks { print(" ", row.id.name, row.id.heroClass, row.tally.wins, "-", row.tally.losses, "versions", row.versions.count) }
        print(" ", stats.classes(nil).map { "\($0.id) \($0.tally.wins)-\($0.tally.losses)" }.joined(separator: ", "))
    }
}
