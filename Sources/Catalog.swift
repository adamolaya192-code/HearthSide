import Foundation

private enum CatalogError: LocalizedError {
    case badData, badDeck, missing(Int)
    var errorDescription: String? {
        switch self {
        case .badData: return "本地卡牌数据不完整，请重新构建卡表。"
        case .badDeck: return "未识别到完整的套牌代码，请从游戏重新复制一套牌。"
        case .missing(let id): return "卡表缺少编号为 \(id) 的卡牌，请更新卡表。"
        }
    }
}

final class Catalog {
    private let cards: [Int: Card]
    private let ids: [String: Int]

    init(url: URL) throws {
        let text = try String(contentsOf: url, encoding: .utf8)
        var cards = [Int: Card](), ids = [String: Int]()
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 6, let dbf = Int(fields[1]), let cost = Int(fields[3]),
                  !fields[0].isEmpty, !fields[2].isEmpty else { throw CatalogError.badData }
            let id = String(fields[0])
            guard ids[id] == nil, cards[dbf] == nil else { throw CatalogError.badData }
            cards[dbf] = Card(id: id, dbfId: dbf, name: String(fields[2]), cost: cost,
                              cardClass: String(fields[4]), type: String(fields[5]))
            ids[id] = dbf
        }
        guard !cards.isEmpty else { throw CatalogError.badData }
        self.cards = cards
        self.ids = ids
    }

    var all: Dictionary<Int, Card>.Values { cards.values }
    func card(id: String) -> Card? { ids[id].flatMap { cards[$0] } }
    func card(dbfId: Int) -> Card? { cards[dbfId] }

    /// Accept a bare code or Hearthstone's exported, annotated deck text.
    func decode(_ text: String, name: String? = nil) throws -> Deck {
        let lines = text.split(whereSeparator: { $0.isNewline }).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let codes = lines.filter { $0.hasPrefix("AAE") }
        guard codes.count == 1, let code = codes.first, code.utf8.count <= 16384,
              let bytes = Data(base64Encoded: code) else { throw CatalogError.badDeck }

        // https://hearthsim.info/docs/deckstrings/ — v1 groups 1x, 2x, and Nx entries.
        var input = DeckReader(bytes: bytes)
        guard try input.number() == 0, try input.number() == 1,
              try input.number() > 0 else { throw CatalogError.badDeck }
        let heroes = try input.number()
        guard (1...16).contains(heroes) else { throw CatalogError.badDeck }
        for _ in 0..<heroes { _ = try input.number() }

        var main = [Card: Int]()
        var missing: Int?
        try input.readCards(sideboard: false) { id, count in
            if cards[id] == nil { missing = id }
            main[cards[id] ?? .unlisted, default: 0] += count
        }
        // A new release may add a few cards before the table is updated. A code
        // without a single known card is more likely damaged.
        if let missing, main.count == 1 { throw CatalogError.missing(missing) }
        // Legacy codes end here. Newer codes append a flag and optional sideboard.
        if !input.finished {
            switch try input.number() {
            case 0: break
            case 1: try input.readCards(sideboard: true) { _, _ in }
            default: throw CatalogError.badDeck
            }
        }
        guard !main.isEmpty, input.finished else { throw CatalogError.badDeck }
        let title = lines.first { $0.hasPrefix("###") }.map { String($0.dropFirst(3)) }
        let label = [name, title].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? "导入套牌"
        return Deck(name: label, code: code, cards: main)
    }

    /// Which mode a code is for: 1 Wild, 2 Standard. Nil if it isn't a code.
    static func format(of code: String) -> Int? {
        guard let bytes = Data(base64Encoded: code) else { return nil }
        var input = DeckReader(bytes: bytes)
        guard (try? input.number()) == 0, (try? input.number()) == 1 else { return nil }
        return try? input.number()
    }

    /// The code of a Standard deck, as the game writes it. Nil without the class's own hero.
    func encode(_ cards: [Card: Int], heroClass: String) -> String? {
        let heroes = (1...99).lazy.compactMap { self.card(id: String(format: "HERO_%02d", $0)) }
        guard let hero = heroes.first(where: { $0.cardClass == heroClass && $0.type == "HERO" }) else { return nil }
        var bytes = [UInt8]()
        func write(_ n: Int) {
            var n = n
            while n > 127 { bytes.append(UInt8(n & 127 | 128)); n >>= 7 }
            bytes.append(UInt8(n))
        }
        for n in [0, 1, 2, 1, hero.dbfId] { write(n) }
        let sorted = cards.sorted { $0.key.dbfId < $1.key.dbfId }
        for group in [sorted.filter { $0.value == 1 }, sorted.filter { $0.value == 2 }] {
            write(group.count)
            group.forEach { write($0.key.dbfId) }
        }
        let more = sorted.filter { $0.value > 2 }
        write(more.count)
        more.forEach { write($0.key.dbfId); write($0.value) }
        write(0) // no sideboard
        return Data(bytes).base64EncodedString()
    }
}

private struct DeckReader {
    let bytes: Data
    var index = 0
    var finished: Bool { index == bytes.count }

    mutating func number() throws -> Int {
        var n = 0
        for shift in stride(from: 0, to: 35, by: 7) {
            guard !finished else { throw CatalogError.badDeck }
            let byte = bytes[index]
            index += 1
            n |= Int(byte & 127) << shift
            if byte < 128 { return n }
        }
        throw CatalogError.badDeck
    }

    mutating func readCards(sideboard: Bool, visit: (Int, Int) throws -> Void) throws {
        for group in 1...3 {
            let entries = try number()
            guard entries <= bytes.count - index else { throw CatalogError.badDeck }
            for _ in 0..<entries {
                let id = try number()
                let count = group < 3 ? group : try number()
                guard id > 0, (1...1000).contains(count) else { throw CatalogError.badDeck }
                if sideboard { _ = try number() } // the owner of this sideboard card
                try visit(id, count)
            }
        }
    }
}
