import Foundation

/// Answers that are kept on this Mac: what comes back, also with other card data, and what a
/// damaged file does. Everything happens in a temporary folder. Nothing is sent.
@main
struct CounterHistoryCheck {
    static func verify(_ ok: Bool, _ detail: String) {
        print(ok ? "OK" : "Failed:", detail)
        if !ok { exit(1) }
    }
    static func plain(_ prose: [Prose]) -> String {
        prose.map { part in switch part { case .text(let text): return text; case .card(let card): return "<\(card.id) \(card.name) \(card.cost)>" } }.joined()
    }
    /// Everything that the page shows of an answer, and what it copies.
    static func shown(_ plan: CounterPlan, _ foe: CounterFoe) -> [String] {
        func rows(_ deck: Deck) -> String { deck.cards.map { "\($0.key.id) \($0.key.name) \($0.key.cost) x\($0.value)" }.sorted().joined(separator: "\n") }
        return [plan.heroClass, foe.heroClass, String(plan.dust), plan.deck.code, plan.deck.name, foe.deck.code, foe.deck.name, rows(plan.deck), rows(foe.deck),
                plain(plan.why), plain(plan.core), plain(plan.weakness)] + (plan.keep + plan.watch).map { $0.card.id + plain($0.text) } + plan.turns.map { $0.when + plain($0.text) }
    }

    static func main() throws {
        setbuf(stdout, nil)
        let files = FileManager.default, root = files.temporaryDirectory.appendingPathComponent("counter-history-" + UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let table = try String(contentsOfFile: "Resources/cards.tsv", encoding: .utf8)
        let printed = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "Resources/details.json"))) as! [String: [String: Any]]
        /// The card data as it could be after an update.
        func data(_ name: String, _ change: (inout [String], inout [String: [String: Any]]) -> Void) throws -> CardBook {
            var lines = table.components(separatedBy: "\n"), info = printed
            change(&lines, &info)
            let cards = root.appendingPathComponent(name + ".tsv"), details = root.appendingPathComponent(name + ".json")
            try lines.joined(separator: "\n").write(to: cards, atomically: true, encoding: .utf8)
            try JSONSerialization.data(withJSONObject: info).write(to: details)
            let catalog = try Catalog(url: cards), loaded = CardDetails(url: details)
            return CardBook(catalog: catalog, related: Related(catalog: catalog, details: loaded), details: loaded)
        }
        let book = try data("now") { _, _ in }

        // MARK: The stored answers, with the short codes of this card data
        let stored = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "Tests/CounterAnswers.json"))) as! [[String: Any]]
        func shorts(_ book: CardBook) throws -> (String) -> String {
            let lines = book.question(against: try book.recognise(stored[0]["foe"] as! String)).text.split(separator: "\n").filter { !$0.contains("张 ") }
            return { id in
                guard let card = book.catalog.card(id: id) else { return "Z999" }
                return lines.first { $0.contains(" \(card.name) \(card.cost)费") }.map { String($0.prefix { $0 != " " }) } ?? "Z999"
            }
        }
        let short = try shorts(book)
        func coded(_ value: Any) -> Any {
            if let fields = value as? [String: Any] { return fields.reduce(into: [String: Any]()) { $0[$1.key] = $1.key == "card" ? short($1.value as! String) : coded($1.value) } }
            if let list = value as? [Any] { return list.map(coded) }
            if let text = value as? String { return text.replacing(#/\[([A-Za-z0-9_]+)\]/#) { "[" + short(String($0.1)) + "]" } }
            return value
        }
        let answers = try stored.map { entry -> (plan: CounterPlan, foe: CounterFoe) in
            let foe = try book.recognise(entry["foe"] as! String)
            return (try book.read(JSONSerialization.data(withJSONObject: coded(entry["answer"]!)), against: foe), foe)
        }

        // MARK: Kept and read again
        let support = root.appendingPathComponent("support"), store = CounterStore(folder: support.appendingPathComponent("counter"))
        verify(store.load().records.isEmpty && store.load().broken == 0 && !files.fileExists(atPath: support.path), "nothing is made before the first answer")
        // The older data next to it.
        let matches = try History(folder: support)
        var game = Match(id: "game", time: Date(), deck: nil, data: MatchSnapshot())
        (game.data.outcome, game.data.format, game.data.gameType) = (.won, "FT_STANDARD", "GT_RANKED")
        try matches.save(game)
        let before = try files.contentsOfDirectory(atPath: support.path).sorted(), games = try matches.recent().count
        let start = Date(timeIntervalSince1970: 1_798_382_700.25)
        for (i, answer) in answers.enumerated() {
            try store.save(CounterRecord(answer.plan, against: answer.foe, time: start.addingTimeInterval(Double(i)*60), book: book), as: "answer-\(i)")
        }
        try verify(files.contentsOfDirectory(atPath: support.path).sorted() == (before + ["counter"]).sorted() && matches.recent().count == games && games == 1, "the matches are left alone")
        let loaded = store.load()
        verify(loaded.records.count == answers.count && loaded.broken == 0, "\(answers.count) answers, one file each")
        for (i, answer) in answers.enumerated() {
            let record = loaded.records["answer-\(i)"]!, result = record.result("answer-\(i)", in: book)!
            verify(shown(result.plan, result.foe) == shown(answer.plan, answer.foe) && result.notes.isEmpty && result.lost.isEmpty &&
                   abs(result.time.timeIntervalSince(start) - Double(i)*60) < 0.001, "the same as before: \(result.title)，\(result.date)")
            verify(result.gist.count > 5 && plain(answer.plan.core).replacing(#/<[^ ]+ ([^>]+) [0-9]+>/#) { String($0.1) }.hasPrefix(result.gist) && "。！？".contains(result.gist.last!), "   " + result.gist)
        }
        let twice = Dictionary(grouping: loaded.records.values) { $0.foe.code }
        verify(twice.values.contains { $0.count > 1 }, "the same code more than once, every answer is kept")

        // What is in a file: IDs that stay valid, and nothing about the player or this Mac.
        let file = store.folder.appendingPathComponent("answer-0.json"), text = try String(contentsOf: file, encoding: .utf8)
        let ids = Set(answers[0].plan.deck.cards.keys.map(\.id)).union(answers[0].foe.deck.cards.keys.map(\.id))
        verify(ids.allSatisfy { text.contains("\"\($0)\"") && !text.contains("\"\(short($0))\"") } && !text.contains("[" + short(ids.first!) + "]"), "cards by ID, not by the short code of the day")
        verify(![NSUserName(), NSFullUserName(), "/Users/", "/var/"].contains { $0.count > 1 && text.contains($0) }, "nothing about this Mac, \(text.utf8.count/1000) KB")

        // MARK: Other card data
        let record = loaded.records["answer-0"]!, answer = answers[0]
        let mine = answer.plan.deck.cards.keys.sorted { $0.dbfId < $1.dbfId }, tip = answer.plan.keep[0].card, watched = answer.plan.watch[0].card
        func drop(_ lines: inout [String], _ ids: Set<String>) { lines.removeAll { line in line.split(separator: "\t").contains { ids.contains(String($0)) } } }
        // With other cards to choose from, a short code stands for another card.
        let others = try data("fewer") { lines, _ in drop(&lines, Set(book.catalog.all.filter { !ids.contains($0.id) && book.details.lookup($0)?.set == "CORE" }.map(\.id))) }
        verify(try ids.contains { try shorts(others)($0) != short($0) }, "the short codes have changed")
        let moved = record.result("a", in: others)!
        verify(shown(moved.plan, moved.foe) == shown(answer.plan, answer.foe) && moved.notes.isEmpty, "but the answer is the same")

        let fewer = record.result("a", in: try data("lost") { lines, info in
            drop(&lines, [tip.id, watched.id])
            info[tip.id] = nil
            info[watched.id] = nil
        })!
        verify(shown(fewer.plan, fewer.foe) == shown(answer.plan, answer.foe) && fewer.notes.count == 1 && fewer.notes[0].contains("没有") && fewer.notes[0].contains("「\(tip.name)」"),
               "cards that are gone from the data: " + fewer.notes.joined())
        verify(fewer.lost[tip] == book.details.lookup(tip)!.text && fewer.lost[watched] == book.details.lookup(watched)!.text, "their effects are still there")

        let rotated = record.result("a", in: try data("rotated") { _, info in info[mine[0].id]!["set"] = "LEGACY" })!
        verify(rotated.notes.count == 1 && rotated.notes[0].contains("「\(mine[0].name)」已经不在标准模式") && shown(rotated.plan, rotated.foe) == shown(answer.plan, answer.foe),
               "a card that left Standard: " + rotated.notes.joined())
        let changed = record.result("a", in: try data("changed") { _, info in
            info[tip.id]!["text"] = "没有效果"
            info[watched.id]!["text"] = (info[watched.id]!["text"] as! String).replacingOccurrences(of: "。", with: "。\n") // only another line break
        })!
        verify(changed.notes == ["「\(tip.name)」后来改过，下面的说法可能对不上。"], "a card that was changed: " + changed.notes.joined())
        let dearer = record.result("a", in: try data("dearer") { lines, _ in
            let i = lines.firstIndex { $0.split(separator: "\t").contains(Substring(tip.id)) }!
            lines[i] = lines[i].replacingOccurrences(of: "\t\(tip.cost)\t", with: "\t9\t")
        })!
        verify(dearer.plan.keep[0].card.cost == 9 && dearer.plan.deck.cards.keys.contains { $0.id == tip.id && $0.cost == 9 } && dearer.notes.count == 1, "a card that costs more now, in its present form")

        // MARK: Damaged files
        let whole = try Data(contentsOf: file)
        var other = try JSONSerialization.jsonObject(with: whole) as! [String: Any]
        other["mood"] = ["later": 1]
        try JSONSerialization.data(withJSONObject: other).write(to: store.folder.appendingPathComponent("later.json"))
        verify(store.load().records["later"] == record, "a field from a later version is no harm")
        other["heroClass"] = nil
        let damage: [String: Data] = ["half": whole.prefix(whole.count/2), "empty": Data(), "words": Data("抱歉".utf8), "part": try JSONSerialization.data(withJSONObject: other)]
        for (name, data) in damage { try data.write(to: store.folder.appendingPathComponent(name + ".json")) }
        try Data("x".utf8).write(to: store.folder.appendingPathComponent(".DS_Store"))
        var after = store.load()
        verify(after.records.count == answers.count+1 && after.broken == damage.count, "\(damage.count) damaged files are skipped, the others are there")
        try store.save(CounterRecord(answers[1].plan, against: answers[1].foe, time: Date(), book: book), as: "new")
        after = store.load()
        verify(try after.records.count == answers.count+2 && damage.allSatisfy { try Data(contentsOf: store.folder.appendingPathComponent($0.key + ".json")) == $0.value }, "and stay as they are")
        var strange = try JSONSerialization.jsonObject(with: whole) as! [String: Any]
        strange["faces"] = [Any]()
        strange["core"] = [["text": "先用"], ["card": "NO_SUCH_CARD"]]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        verify(try decoder.decode(CounterRecord.self, from: JSONSerialization.data(withJSONObject: strange)).result("a", in: book) == nil, "a card that nobody knows")

        // MARK: A disk that can't be written
        try Data().write(to: root.appendingPathComponent("file"))
        var reason = ""
        do { try CounterStore(folder: root.appendingPathComponent("file/counter")).save(record, as: "a") } catch { reason = error.localizedDescription }
        verify(!reason.isEmpty, "is reported: " + reason)

        // MARK: A year of use
        let big = CounterStore(folder: root.appendingPathComponent("many"))
        for i in 0..<400 { try big.save(record, as: String(i)) }
        let began = Date(), many = big.load().records, read = Date()
        let all = many.compactMap { $1.result($0, in: book) }
        verify(all.count == 400, String(format: "400 answers: %.0f ms to read, %.0f ms to look up", read.timeIntervalSince(began)*1000, Date().timeIntervalSince(read)*1000))
        print("OK counter history")
    }
}
