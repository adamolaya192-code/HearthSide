import Foundation

/// swiftc -swift-version 5 -O Sources/{Models,Catalog,CardDetails,Engine,LogFeed,Stats,Storage,Related}.swift Tests/RelatedCheck.swift -o /tmp/RelatedCheck
/// /tmp/RelatedCheck [Logs folder]
/// The logs contain every option that the game offered us, so the lists can be
/// compared with real matches. Logs are only read.
@main
enum RelatedCheck {
    static func check(_ ok: Bool, _ message: String, line: UInt = #line) {
        if ok { return }
        print("Failed:", message, "line", line)
        exit(1)
    }

    static func main() throws {
        let catalog = try Catalog(url: URL(fileURLWithPath: "Resources/cards.tsv"))
        let details = CardDetails(url: URL(fileURLWithPath: "Resources/details.json"))
        let related = Related(catalog: catalog, details: details)
        try rules(catalog, details, related)
        guard let path = CommandLine.arguments.dropFirst().first else { return }
        try replay(URL(fileURLWithPath: path), catalog, details, related)
    }

    static func rules(_ catalog: Catalog, _ details: CardDetails, _ related: Related) throws {
        func info(_ card: Card) -> CardInfo { details.lookup(card)! }
        func card(_ id: String) -> Card { catalog.card(id: id)! }
        func groups(_ id: String, _ hero: String = "SHAMAN", deck: [Card: Int]? = [:], played: Set<String> = []) -> [RelatedGroup] {
            related.groups(for: card(id), in: RelatedContext(heroClass: hero, deck: deck, played: played))
        }
        func has(_ card: Card, _ hero: String) -> Bool { (info(card).classes ?? [card.cardClass]).contains(hero) }

        // Fails when an update brings a new expansion. Then check that the
        // expansions of the year before last have left, and correct the list.
        check(Set(related.pool.map { info($0).set! }) == ["CORE", "EVENT", "EMERALD_DREAM", "THE_LOST_CITY", "TIME_TRAVEL",
                                                          "CATACLYSM", "ESCAPEFROM_VIOLET_HOLD", "BE"], "Standard sets")

        // Each list against its own plain filter.
        let minions = related.pool.filter { $0.type == "MINION" && info($0).tags?.contains("QUEST") != true && (info($0).runes?.count ?? 0) < 3 }
        let shaman = groups("JAIL_987")
        check(shaman.count == 1 && shaman[0].title == "随机获取" && shaman[0].scope == "萨满祭司", "Heading")
        check(Set(shaman[0].cards) == Set(minions.filter { has($0, "SHAMAN") }), "Shaman minions")
        let battlecry = groups("CORE_GIL_836")[0]
        check(battlecry.title == "可发现" && battlecry.phrase == "战吼随从牌" && battlecry.scope == "萨满祭司与中立", "Discover heading")
        check(battlecry.cards.contains(card("CORE_EX1_059")) && battlecry.cards.allSatisfy {
            $0.type == "MINION" && (has($0, "SHAMAN") || has($0, "NEUTRAL")) && info($0).text.contains("战吼")
        }, "Battlecry minions")
        let large = groups("CAP_407", "MAGE")[0]
        check(Set(large.cards) == Set(minions.filter { $0.cost >= 5 && (has($0, "MAGE") || has($0, "NEUTRAL")) }), "Cost at least 5")
        check(large.sections.map(\.title).first == "5 费" && large.sections.last?.title == "10 费以上", "Sections by cost")
        for section in large.sections {
            let own = section.cards.map { has($0, "MAGE") }
            check(own == own.sorted { $0 && !$1 }, "Own class comes first")
        }

        // One minion for each type that wasn't used yet.
        let map = groups("TLC_464")[0], later = groups("TLC_464", played: ["NAGA", "BEAST"])[0]
        check(map.note != nil && map.sections.map(\.cards.count) == map.sections.map(\.cards.count).sorted(), "Rare types first")
        check(map.sections.contains { $0.title == "纳迦" } && !later.sections.contains { $0.title == "纳迦" || $0.title == "野兽" }, "Used types")
        check(map.cards.count == Set(map.cards).count && map.cards.count < map.sections.reduce(0) { $0 + $1.cards.count }, "Dual types are counted once")

        // Particular cards, some of which depend on the class.
        func made(_ id: String, _ hero: String = "SHAMAN") -> [String] { groups(id, hero).first { $0.title == "相关卡牌" }?.cards.map(\.id) ?? [] }
        check(made("CORE_EX1_246").count == 1 && made("JAIL_458").count == 4 && made("EDR_814", "DEATHKNIGHT") == ["EDR_810t"], "Tokens")
        check(made("CATA_561").contains("CATA_565t") && !made("CATA_561", "MAGE").contains("CATA_565t"), "Soldier of the class")
        check(groups("FIR_900", "DEATHKNIGHT").last?.cards.count == 10, "Dark gifts")

        // Effects that search the deck list what is left in it.
        let spell = card("TLC_464"), minion = card("JAIL_800")
        let left = groups("EDR_856", deck: [spell: 2, minion: 1])[0]
        check(left.title == "可从牌库发现" && left.copies == [minion: 1] && left.note == nil, "Own deck")
        check(groups("EDR_856", deck: [spell: 2])[0].note != nil && groups("EDR_856", deck: nil).isEmpty, "Empty or unknown deck")

        // 拼装 combines two halves by rules that the card doesn't tell.
        for id in ["BE_044", "BE_257", "CORE_GVG_085"] { check(groups(id).isEmpty, "Nothing to list for " + id) }
        check(groups("CORE_GIL_836", "").isEmpty, "Class not known yet")

        let start = Date()
        var listed = 0, longest = 0.0
        for source in related.pool {
            let one = Date(), own = info(source).classes?.first ?? source.cardClass
            let found = related.groups(for: source, in: RelatedContext(heroClass: own == "NEUTRAL" ? "SHAMAN" : own, deck: [minion: 1]))
            longest = max(longest, Date().timeIntervalSince(one))
            if !found.isEmpty { listed += 1 }
            for group in found {
                check(!group.title.isEmpty && (!group.cards.isEmpty || group.note != nil), "Empty group for " + source.id)
                check(group.sections.allSatisfy { Set($0.cards).count == $0.cards.count }, "Repeated card for " + source.id)
                if group.title == "可发现" { check(!group.cards.contains { $0.name == source.name }, source.id + " can't offer itself") }
            }
        }
        check(related.pool.count > 1200 && listed > 450, "Cards with a list: \(listed) of \(related.pool.count)")

        // A table downloaded by an older version has none of the new fields.
        let old = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: old) }
        let rows = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "Resources/details.json"))) as! [String: [String: Any]]
        try JSONSerialization.data(withJSONObject: rows.mapValues { row in
            row.filter { !["set", "classes", "school", "tags", "runes", "races"].contains($0.key) }
        }).write(to: old)
        let older = CardDetails(url: old)
        check(older.lookup(spell)?.text == info(spell).text, "Older table is readable")
        check(Related(catalog: catalog, details: older).groups(for: card("CORE_GIL_836"), in: RelatedContext(heroClass: "SHAMAN")).isEmpty, "Older table gives no list")
        print("Rules passed.", listed, "of", related.pool.count, "Standard cards have a list. All in", String(format: "%.1f s, slowest %.0f ms", Date().timeIntervalSince(start), longest*1000))
    }

    static func replay(_ root: URL, _ catalog: Catalog, _ details: CardDetails, _ related: Related) throws {
        var games = 0, choices = 0, options = 0, skipped: [String: Int] = [:], misses: [String] = [], seen = Set<String>()
        let dirs = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        for dir in dirs.sorted(by: { $0.path < $1.path }) where dir.lastPathComponent.hasPrefix("Hearthstone_") {
            var engine: Engine?, deck: Deck?, source: Card?, offered: [Card] = []
            func compare() {
                defer { source = nil; offered = [] }
                guard let source, !offered.isEmpty, let data = engine?.snapshot() else { return }
                let context = RelatedContext(data, deck: deck, mine: true, details: details)
                let groups = related.groups(for: source, in: context).filter { $0.title.hasSuffix("发现") }
                guard !groups.isEmpty else { skipped[source.name + " " + source.id, default: 0] += 1; return }
                choices += 1
                options += offered.count
                seen.insert(source.name)
                // CORE and first prints share a name.
                let names = Set(groups.flatMap(\.cards).map(\.name))
                for card in offered where !names.contains(card.name) {
                    misses.append("\(source.name) \(source.id) -> \(card.name) \(card.id) \(card.cost)费, game \(games) turn \(data.turn) class \(context.heroClass)")
                }
            }
            // The feed drops the choices, so only take the decks from it.
            var queued: [Deck?] = []
            try LogFeed(directory: dir).poll { event in
                if case .start(_, let code) = event { queued.append(code.flatMap { try? catalog.decode($0.code) }) }
            }
            guard let log = try? String(contentsOf: dir.appendingPathComponent("Power.log"), encoding: .utf8) else { continue }
            for line in log.split(separator: "\n") {
                guard let mark = line.range(of: "GameState.DebugPrint") else { continue }
                guard line[mark.upperBound...].hasPrefix("EntityChoices() - ") else {
                    if source != nil { compare() }
                    if line.hasSuffix("CREATE_GAME") {
                        games += 1
                        deck = queued.isEmpty ? nil : queued.removeFirst()
                        engine = Engine(catalog: catalog, deck: deck)
                    }
                    engine?.consume(String(line))
                    continue
                }
                let body = line[mark.upperBound...].dropFirst("EntityChoices() - ".count).drop { $0 == " " }
                func card() -> Card? {
                    guard let start = body.range(of: " cardId=") else { return nil }
                    return catalog.card(id: String(body[start.upperBound...].prefix { $0 != " " && $0 != "]" }))
                }
                if body.hasPrefix("id=") { compare() }
                // The second pick of 登山地图 comes from an enchantment, TLC_464e.
                if body.hasPrefix("Source="), let from = card() {
                    source = from.type == "ENCHANTMENT" ? catalog.card(id: String(from.id.dropLast())) ?? from : from
                }
                if body.hasPrefix("Entities["), let option = card() { offered.append(option) }
            }
            compare()
        }
        print("games", games, "choices", choices, "options", options, "from", seen.count, "cards, missing", misses.count)
        misses.forEach { print("  ", $0) }
        check(choices > 0 && misses.isEmpty, "The game offered cards that the list doesn't have")
        print("other sources:", skipped.sorted { $0.key < $1.key }.map { "\($0.key) ×\($0.value)" }.joined(separator: ", "))
    }
}
