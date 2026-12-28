import Foundation

/// An answer as it is kept on this Mac. Cards are named by ID, with what was printed on them, so that
/// it can still be read when the card table has moved on. The short codes that the AI uses can't.
/// A field that is added later must be Optional. Otherwise the older files can't be read any more.
struct CounterRecord: Codable, Equatable {
    struct Piece: Codable, Equatable { // one of the two
        var text: String?
        var card: String?
    }
    struct Tip: Codable, Equatable { let card: String, text: [Piece] }
    struct Phase: Codable, Equatable { let when: String, text: [Piece] }
    struct Pile: Codable, Equatable { let code: String, cards: [String: Int] }
    struct Face: Codable, Equatable { let card: Card, info: CardInfo? }

    let time: Date
    let heroClass: String, dust: Int
    let foe: Pile, ours: Pile
    let why: [Piece], core: [Piece], weakness: [Piece]
    let keep: [Tip], turns: [Phase], watch: [Tip]
    let faces: [Face] // every card above, as it was then
}

/// An answer to look at, with the cards as they are now.
struct CounterResult: Identifiable {
    let id: String
    let time: Date
    let foe: CounterFoe
    let plan: CounterPlan
    var notes: [String] // what no longer holds
    let lost: [Card: String] // the effects of cards that the table doesn't have any more

    var title: String { (HeroClass.name(plan.heroClass) ?? "未知职业") + "，克制" + (HeroClass.name(foe.heroClass) ?? "对手") }
    /// The first sentence of how to play it, which tells one deck from another in a list.
    var gist: String {
        let text = plan.core.map { part in switch part { case .text(let text): return text; case .card(let card): return card.name } }
            .joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return text.firstIndex(where: "。！？\n".contains).map { String(text[...$0]) } ?? text
    }
    var date: String {
        let sameYear = Calendar.current.isDate(time, equalTo: Date(), toGranularity: .year)
        return (sameYear ? Self.day : Self.year).string(from: time)
    }
    private static let day = clock("M月d日 HH:mm"), year = clock("yyyy年M月d日 HH:mm")
    private static func clock(_ format: String) -> DateFormatter {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = format
        return clock
    }
}

extension CounterRecord {
    init(_ plan: CounterPlan, against foe: CounterFoe, time: Date, book: CardBook) {
        var cards = Set(plan.deck.cards.keys).union(foe.deck.cards.keys)
        func pieces(_ prose: [Prose]) -> [Piece] {
            prose.map { part in
                switch part {
                case .text(let text): return Piece(text: text)
                case .card(let card): cards.insert(card); return Piece(card: card.id)
                }
            }
        }
        func tips(_ tips: [CounterPlan.Tip]) -> [Tip] { tips.map { cards.insert($0.card); return Tip(card: $0.card.id, text: pieces($0.text)) } }
        func pile(_ deck: Deck) -> Pile { Pile(code: deck.code, cards: Dictionary(deck.cards.map { ($0.key.id, $0.value) }, uniquingKeysWith: +)) }
        (self.time, heroClass, dust) = (time, plan.heroClass, plan.dust)
        (self.foe, ours) = (pile(foe.deck), pile(plan.deck))
        (why, core, weakness) = (pieces(plan.why), pieces(plan.core), pieces(plan.weakness))
        (keep, watch) = (tips(plan.keep), tips(plan.watch))
        turns = plan.turns.map { Phase(when: $0.when, text: pieces($0.text)) }
        faces = cards.sorted { $0.id < $1.id }.map { Face(card: $0, info: book.details.lookup($0)) }
    }

    /// Nil when it names a card that nobody knows, which only a damaged file does.
    func result(_ id: String, in book: CardBook) -> CounterResult? {
        let old = Dictionary(faces.map { ($0.card.id, $0) }, uniquingKeysWith: { first, _ in first })
        var isWhole = true
        func card(_ id: String) -> Card {
            if let card = book.catalog.card(id: id) ?? old[id]?.card { return card }
            isWhole = false
            return .unlisted
        }
        func prose(_ pieces: [Piece]) -> [Prose] { pieces.compactMap { $0.card.map { .card(card($0)) } ?? $0.text.map { .text($0) } } }
        func tips(_ tips: [Tip]) -> [CounterPlan.Tip] { tips.map { .init(card: card($0.card), text: prose($0.text)) } }
        func deck(_ pile: Pile, _ name: String) -> Deck {
            Deck(name: name, code: pile.code, cards: Dictionary(pile.cards.map { (card($0.key), $0.value) }, uniquingKeysWith: +))
        }
        let foe = CounterFoe(deck: deck(self.foe, "对手的套牌"))
        let plan = CounterPlan(deck: deck(ours, "克制" + (HeroClass.name(foe.heroClass) ?? "对手")), heroClass: heroClass,
                               why: prose(why), core: prose(core), weakness: prose(weakness), keep: tips(keep),
                               turns: turns.map { .init(when: $0.when, text: prose($0.text)) }, watch: tips(watch), dust: dust)
        guard isWhole else { return nil }

        let lost = faces.filter { book.catalog.card(id: $0.card.id) == nil }
        let gone = plan.deck.cards.keys.filter { book.catalog.card(id: $0.id) != nil && !book.isStandard($0) }
        let changed = faces.filter { face in book.catalog.card(id: face.card.id).map { face.differs(from: $0, book.details.lookup($0)) } ?? false }
        func names(_ cards: [Card]) -> String {
            let cards = cards.sorted { ($0.cost, $0.dbfId) < ($1.cost, $1.dbfId) }
            return cards.prefix(2).map { "「\($0.name)」" }.joined() + (cards.count > 2 ? "等 \(cards.count) 种牌" : "")
        }
        var notes: [String] = []
        if !lost.isEmpty { notes.append("现在的卡牌数据里没有" + names(lost.map(\.card)) + "，按分析时的样子显示。") }
        if !gone.isEmpty { notes.append("新卡组里的" + names(gone) + "已经不在标准模式，这套代码现在可能用不了。") }
        if !changed.isEmpty { notes.append(names(changed.map(\.card)) + "后来改过，下面的说法可能对不上。") }
        return CounterResult(id: id, time: time, foe: foe, plan: plan, notes: notes,
                             lost: Dictionary(lost.map { ($0.card, $0.info?.text ?? "") }, uniquingKeysWith: { first, _ in first }))
    }
}

private extension CounterRecord.Face {
    /// Only what is printed on the card counts, not how the data describes it.
    func differs(from now: Card, _ info: CardInfo?) -> Bool {
        if (card.name, card.cost, card.type) != (now.name, now.cost, now.type) { return true }
        guard let before = self.info, let info else { return false }
        func words(_ text: String) -> String { Related.oneLine(text).filter { !$0.isWhitespace } }
        return [before.attack, before.health, before.durability, before.armor] != [info.attack, info.health, info.durability, info.armor] ||
            words(before.text) != words(info.text)
    }
}

/// One file for each answer, so that a damaged one can't take the others with it. It is left where it is.
struct CounterStore {
    var folder = Paths.support.appendingPathComponent("counter")

    func save(_ record: CounterRecord, as id: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = .sortedKeys
        try encoder.encode(record).write(to: folder.appendingPathComponent(id + ".json"), options: .atomic)
    }
    /// By ID, and how many files can't be read.
    func load() -> (records: [String: CounterRecord], broken: Int) {
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        var records: [String: CounterRecord] = [:]
        for file in files {
            if let data = try? Data(contentsOf: file), let record = try? decoder.decode(CounterRecord.self, from: data) {
                records[file.deletingPathExtension().lastPathComponent] = record
            }
        }
        return (records, files.count - records.count)
    }
}
