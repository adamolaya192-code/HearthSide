import Foundation

/// The question about a deck, the rules that an answer must keep, and the deck codes.
/// The answers in CounterAnswers.json came from Codex on 2026-12-27. Nothing is sent here.
@main
struct CounterCheck {
    static func verify(_ ok: Bool, _ detail: String) {
        print(ok ? "OK" : "Failed:", detail)
        if !ok { exit(1) }
    }
    static func plain(_ prose: [Prose]) -> String {
        prose.map { part in switch part { case .text(let text): return text; case .card(let card): return "<" + card.name + ">" } }.joined()
    }
    static func mentioned(_ prose: [Prose]) -> [Card] { prose.compactMap { if case .card(let card) = $0 { return card }; return nil } }

    static func main() throws {
        setbuf(stdout, nil)
        let catalog = try Catalog(url: URL(fileURLWithPath: "Resources/cards.tsv"))
        let details = CardDetails(url: URL(fileURLWithPath: "Resources/details.json"))
        let related = Related(catalog: catalog, details: details)
        let book = CardBook(catalog: catalog, related: related, details: details)
        func card(_ id: String) -> Card { catalog.card(id: id)! }

        // MARK: The opponent's deck
        let stored = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "Tests/CounterAnswers.json"))) as! [[String: Any]]
        let codes = stored.map { $0["foe"] as! String }, priest = codes[0], hunter = codes[2]
        let foe = try book.recognise(priest)
        verify(foe.heroClass == "PRIEST" && foe.deck.cards.values.reduce(0, +) == 30, "a bare code")
        let pasted = try book.recognise("### 某某某的牧师\n# 职业：牧师\n#\n# 2x (1) 任务\n\(priest)\n# 要使用这副套牌，请先复制")
        verify(pasted.deck.cards == foe.deck.cards && pasted.deck.name == "对手的套牌", "the text that the game copies, without its name")
        for text in ["  \(priest) # 说明", "代码：\(priest)", "`\(priest)`", "“\(priest)”，这套", "https://example.com/deck?code=\(priest)&x=1"] {
            verify((try? book.recognise(text))?.deck.cards == foe.deck.cards, "a code within a line: \(text.prefix(12))…")
        }
        func refusal(_ text: String) -> String { do { _ = try book.recognise(text); return "" } catch { return error.localizedDescription } }
        func code(_ format: UInt8, _ cards: [Int]) -> String {
            var bytes: [UInt8] = [0, 1, format, 1, 7, UInt8(cards.count)]
            for var n in cards { while n > 127 { bytes.append(UInt8(n & 127 | 128)); n >>= 7 }; bytes.append(UInt8(n)) }
            return Data(bytes + [0, 0, 0]).base64EncodedString()
        }
        let known = [card("CORE_CS2_029").dbfId, card("CORE_DS1_185").dbfId]
        let old = catalog.card(dbfId: 21)!
        for (text, words) in [("", "没有找到"), ("你好", "没有找到"), (String(priest.dropLast(20)), "不完整"), ("AAECA", "不完整"), (priest + "\n" + hunter, "好几套"),
                              (code(1, known), "狂野"), (code(3, known), "不是标准模式"), (code(2, known + [9_999_999]), "1 张牌认不出来"), (code(2, known + [old.dbfId]), "不在标准模式")] {
            let reason = refusal(text)
            verify(reason.contains(words) && !reason.contains("Error"), "refused: " + reason)
        }
        let double = try book.recognise(priest + "\n" + priest)
        verify(double.deck.cards == foe.deck.cards, "the same code twice")
        // 奇闻 cards bring others into a deck. Those are no part of Standard on their own.
        verify((try? book.recognise(code(2, known + [card("TIME_609").dbfId, card("TIME_609t1").dbfId])))?.deck.cards.count == 4, "cards that come with a 奇闻 card")

        // MARK: The question
        let question = book.question(against: foe), lines = question.text.split(separator: "\n").map(String.init)
        let choice = lines.drop { !$0.hasPrefix("可以用的牌") }.filter { $0.range(of: "^[A-Z][0-9]+ ", options: .regularExpression) != nil }
        let special = related.pool.filter { card in ["奇闻", "构筑套牌时", "套牌容量", "你的套牌为"].contains { details.lookup(card)!.text.contains($0) } }
        verify(related.pool.count == 1328 && special.count == 14 && choice.count == 1328-14, "\(choice.count) cards to choose from, without \(special.map(\.name).joined(separator: "、"))")
        verify(Set(choice.map { $0.split(separator: " ")[0] }).count == choice.count, "every card has its own code")
        verify(!special.contains { card in choice.contains { $0.contains(" \(card.name) ") } }, "none that change how a deck is built")
        verify(lines.filter { $0.range(of: "^[12]张 ", options: .regularExpression) != nil }.count == foe.deck.cards.count && lines.contains("对手是牧师，套牌："), "the opponent's cards")
        verify(HeroClass.all.allSatisfy { hero in lines.contains { $0.hasPrefix(hero.name + "：") && $0.count > hero.name.count+5 } }, "eleven hero powers")
        verify(!question.text.contains("<"), "nothing left to fill in")
        verify(choice.contains { $0.hasSuffix(" 寒冰箭 2费法术（冰霜）：对一个角色造成3点伤害，并使其冻结。") } && choice.contains { $0.contains(" 拼接骑士 2费随从3/4（符文鲜血鲜血鲜血）：吸血") } &&
               choice.contains { $0.contains(" 协作火花 ") && $0.contains("猎人、圣骑士") }, "type, runes and shared classes")
        verify((try JSONSerialization.jsonObject(with: Data(question.shape.utf8)) as? [String: Any])?["required"] as? [String] ==
               ["hero", "why", "core", "keep", "turns", "watch", "weakness", "cards"], "the shape is valid JSON")
        print("   \(question.text.count) characters")

        // Nothing about the player: neither from this Mac, nor from the pasted text, nor from the logs.
        let logs = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "/Applications/Hearthstone/Logs")
        var private_: Set<String> = [NSUserName(), NSFullUserName(), NSHomeDirectory(), "/Users/", "/Applications", "/var/", "某某某", priest, hunter]
        let own = private_.count
        var real: [String] = []
        for session in (try? FileManager.default.contentsOfDirectory(at: logs, includingPropertiesForKeys: nil)) ?? [] {
            if let text = try? String(contentsOf: session.appendingPathComponent("Decks.log"), encoding: .utf8) {
                for line in text.split(whereSeparator: \.isNewline) {
                    if let tail = line.split(whereSeparator: \.isWhitespace).last, tail.hasPrefix("AAE") { real.append(String(tail)) }
                    if let name = line.range(of: "### ") { private_.insert(String(line[name.upperBound...])) }
                }
            }
            if let text = try? String(contentsOf: session.appendingPathComponent("Power.log"), encoding: .utf8) {
                for match in text.matches(of: #/PlayerName=([^\s]+)/#) { private_.insert(String(match.1)); private_.insert(String(match.1.prefix { $0 != "#" })) }
            }
        }
        private_ = private_.filter { $0.count > 1 && !["UNKNOWN", "HUMAN", "PLAYER"].contains($0) }
        let sent = [question, book.question(against: pasted), book.question(against: foe, after: Data("{}".utf8), CounterFault(reasons: ["一共 29 张"]))]
        for question in sent {
            let all = question.role + question.text + question.shape
            verify(!private_.contains { all.contains($0) } && !all.contains("AAE"), "no trace of the player among \(private_.count) names and paths (\(own) from this Mac)")
        }
        verify(sent[2].text.hasPrefix(question.text) && sent[2].text.contains("- 一共 29 张\n"), "the second question tells what was wrong")

        // MARK: Deck codes
        for code in Set(codes) {
            let deck = try catalog.decode(code)
            // These two were written by hand, without the last byte that the game adds.
            verify(catalog.encode(deck.cards, heroClass: deck.heroClass).flatMap { Data(base64Encoded: $0) } == Data(base64Encoded: code)! + [0], "written like it was read: \(deck.heroClass)")
        }
        var same = 0
        for code in Set(real) {
            let deck = try catalog.decode(code), written = catalog.encode(deck.cards, heroClass: deck.heroClass)!
            let again = try catalog.decode(written)
            verify(again.cards == deck.cards && Catalog.format(of: code) == 2, "a code of the game, written again")
            if written == code { same += 1 }
        }
        verify(real.isEmpty || same > 0, "\(same) of \(Set(real).count) codes of the game are identical, the others have a skin or a sideboard")
        verify(catalog.encode(foe.deck.cards, heroClass: "NEUTRAL") == nil, "no code without a class")
        for hero in HeroClass.all { verify(catalog.encode(foe.deck.cards, heroClass: hero.id) != nil, hero.name) }

        // MARK: The stored answers
        // Codes depend on the card data. The answers name cards by ID.
        var short: [String: String] = [:]
        for card in related.pool { short[card.id] = choice.first { $0.contains(" \(card.name) \(card.cost)费") }.map { String($0.prefix { $0 != " " }) } }
        func coded(_ value: Any) -> Any {
            if let fields = value as? [String: Any] { return fields.reduce(into: [String: Any]()) { $0[$1.key] = $1.key == "card" ? short[$1.value as! String] ?? $1.value : coded($1.value) } }
            if let list = value as? [Any] { return list.map(coded) }
            if let text = value as? String { return text.replacing(#/\[([A-Za-z0-9_]+)\]/#) { "[" + (short[String($0.1)] ?? "Z999") + "]" } }
            return value
        }
        func data(_ answer: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: answer) }
        let answers = stored.map { coded($0["answer"]!) as! [String: Any] }
        for (i, answer) in answers.enumerated() {
            let foe = try book.recognise(codes[i]), plan = try book.read(data(answer), against: foe)
            let ours = Set(plan.deck.cards.keys), theirs = Set(foe.deck.cards.keys)
            let texts = [plan.why, plan.core, plan.weakness] + plan.keep.map(\.text) + plan.turns.map(\.text) + plan.watch.map(\.text)
            let read = try catalog.decode(plan.deck.code)
            verify(plan.deck.cards.values.reduce(0, +) == 30 && plan.deck.heroClass == plan.heroClass && read.cards == plan.deck.cards,
                   "\(stored[i]["name"]!)：\(HeroClass.name(plan.heroClass)!)，\(plan.dust) 尘")
            verify(plan.keep.count == 5 && plan.watch.count == 6 && plan.turns.count == 3 && plan.keep.allSatisfy { ours.contains($0.card) } && plan.watch.allSatisfy { theirs.contains($0.card) },
                   "opening hand and cards to watch are in the right deck")
            verify(texts.allSatisfy { mentioned($0).allSatisfy { ours.contains($0) || theirs.contains($0) } && !$0.isEmpty } && texts.contains { !mentioned($0).isEmpty }, "it only talks about the two decks")
            let raw = [answer["why"], answer["core"], answer["weakness"]].map { ($0 as! String).replacing(#/\[[A-Z0-9]+\]/#, with: "") }
            verify(zip(raw, texts).allSatisfy { $0 == plain($1).replacing(#/<[^>]+>/#, with: "") }, "and nothing of the text is lost")
        }
        // The deck that the main session built by hand, 约 3400 尘.
        let sample = try catalog.decode(hunter)
        verify(book.faults(in: sample.cards, heroClass: "HUNTER").isEmpty, "the hand-made deck is legal")

        // MARK: What is refused
        let good = sample.cards
        func faults(_ change: (inout [Card: Int]) -> Void, _ hero: String = "HUNTER") -> String { var deck = good; change(&deck); return book.faults(in: deck, heroClass: hero).joined(separator: " ") }
        let shot = card("CORE_DS1_185")
        verify(good[shot] == 2 && faults { $0[shot] = 1 }.contains("一共 29 张"), "29 cards")
        verify(faults { $0[shot] = 3 }.contains("放了 3 张，最多 2 张"), "three of a kind")
        verify(faults { $0[shot] = 0 }.contains("放了 0 张"), "none of a kind")
        verify(faults { $0[good.keys.first { details.lookup($0)?.rarity == "LEGENDARY" }!] = 2 }.contains("最多 1 张"), "a legendary twice")
        verify(faults({ _ in }, "MAGE").contains("不是法师能用的牌"), "another class")
        verify(faults { $0[shot] = nil; $0[card("CORE_CS2_029")] = 2 }.contains("不是猎人能用的牌"), "a card of another class")
        verify(faults { $0[shot] = nil; $0[old] = 2 }.contains("不在标准模式里"), "a card that isn't in Standard")
        verify(faults { $0[shot] = 1; $0[card("TIME_609")] = 1 }.contains("不在可以用的牌里"), "a 奇闻 card")
        let shared = related.pool.first { details.lookup($0)?.classes == ["HUNTER", "PALADIN"] && details.lookup($0)?.rarity != "LEGENDARY" }!
        verify(faults { $0[shot] = nil; $0[shared] = 2 }.isEmpty && faults({ $0[shot] = nil; $0[shared] = 2 }, "MAGE").contains(shared.name), "a card of two classes belongs to both")
        func runes(_ wanted: [String]) -> String {
            var deck: [Card: Int] = [:]
            for rune in wanted { deck[related.pool.filter { details.lookup($0)?.runes == rune && deck[$0] == nil && details.lookup($0)?.rarity != "LEGENDARY" }.min { $0.dbfId < $1.dbfId }!] = 2 }
            return book.faults(in: deck, heroClass: "DEATHKNIGHT").filter { !$0.contains("一共") }.joined()
        }
        verify(runes(["BB", "U"]).isEmpty && runes(["B", "F", "U"]).isEmpty && runes(["BU", "BB", "U"]).isEmpty && runes(["BBB", "B"]).isEmpty, "three runes")
        verify(runes(["BB", "UU"]).contains("鲜血 2 个、邪恶 2 个") && runes(["BBB", "F"]).contains("符文位不够") && runes(["BU", "FF"]).contains("符文位不够"), "four runes")

        // MARK: What is left out
        var odd = answers[1]
        let bolt = short["CORE_CS2_029"]!, foreign = short["CORE_DS1_185"]!
        odd["keep"] = (odd["keep"] as! [Any]) + [["card": foreign, "reason": "不在卡组里。"]]
        odd["watch"] = (odd["watch"] as! [Any]) + [["card": bolt, "advice": "这是我们自己的牌。"]]
        odd["core"] = "先用[\(bolt)]，6 点伤害。再用[\(foreign)]打英雄。对牧师胜率 65%。大约赢 70% 的对局。「火球术」和\(bolt)是主力。最后用[Z999]。打第5回合！+2/+2 的「石头」也能用"
        let plan = try book.read(data(odd), against: foe)
        verify(plan.keep.count == 5 && plan.watch.count == 6, "advice about a card in the wrong deck")
        verify(plain(plan.core) == "先用<火球术>，6 点伤害。<火球术>和<火球术>是主力。打第5回合！+2/+2 的「石头」也能用", "sentences about other cards and win rates: " + plain(plan.core))
        verify(plain(book.prose("留[[\(bolt)]]和[ [\(bolt)] ]。", about: Set(plan.deck.cards.keys.map(\.name)))) == plain(book.prose("留[\(bolt)]和[\(bolt)]。", about: Set(plan.deck.cards.keys.map(\.name)))), "two pairs of brackets")
        let marks = plain(book.prose("《火球术》和[\(bolt.lowercased())]。《奥术射击》不在这里。", about: Set(plan.deck.cards.keys.map(\.name))))
        verify(marks == "<火球术>和<火球术>。", "other ways to write a card: " + marks)
        func fault(_ data: Data) -> [String] { do { _ = try book.read(data, against: foe); return [] } catch { return (error as? CounterFault)?.reasons ?? ["?"] } }
        verify(fault(Data("抱歉".utf8)) == ["回答的格式不对。"] && fault(Data()) == ["回答的格式不对。"], "not an answer")
        var short29 = answers[1]
        short29["cards"] = Array((short29["cards"] as! [Any]).dropLast()) + [["card": "Y7", "count": 2]]
        verify(fault(data(short29)) == ["没有编号为 Y7 的牌。", "一共 28 张，应该正好 30 张。"], "an unknown code: " + fault(data(short29)).joined())
        var silent = answers[1]
        silent["why"] = "胜率 60%。"
        silent["watch"] = [Any]()
        verify(fault(data(silent)).count == 2, "a part without anything to show")
        var twice = answers[1]
        twice["cards"] = (twice["cards"] as! [[String: Any]]).flatMap { $0["count"] as! Int == 2 ? [["card": $0["card"]!, "count": 1], ["card": $0["card"]!, "count": 1]] : [$0] }
        let merged = try book.read(data(twice), against: foe)
        verify(merged.deck.cards == plan.deck.cards, "a card listed twice counts together")
        print("OK counter")
    }
}
