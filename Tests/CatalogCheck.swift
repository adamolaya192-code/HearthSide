import Foundation

@main
struct CatalogCheck {
    static func main() throws {
        let catalog = try Catalog(url: URL(fileURLWithPath: "Resources/cards.tsv"))
        let spell = catalog.card(id: "CORE_GIL_836")
        precondition(spell?.name == "炽焰祈咒" && spell?.cost == 1 && spell?.cardClass == "SHAMAN")
        precondition(spell == catalog.card(dbfId: 120572))
        precondition(catalog.card(id: "HERO_02")?.type == "HERO")

        // Header, hero, one single, one pair, one triple.
        let main: [UInt8] = [0, 1, 2, 1, 7, 1, 8, 1, 9, 1, 12, 3]
        let old = try catalog.decode(Data(main).base64EncodedString())
        let extra: [UInt8] = [1, 1, 21, 8, 1, 22, 8, 1, 23, 3, 8]
        let code = Data(main + extra).base64EncodedString()
        let full = try catalog.decode("###  测试套牌\r\n# 注释\r\n\(code)\r\n# 导入说明")
        precondition(full.name == "测试套牌" && full.cards == old.cards)
        precondition(full.cards.values.reduce(0, +) == 6 && full.cards.count == 3)
        for bad in ["", "### 没有代码", code + "\n" + code, "AAECAw==",
                    Data(main + [1, 1, 11]).base64EncodedString(),
                    Data(main + [128, 128, 128, 128, 128]).base64EncodedString()] {
            let decoded = try? catalog.decode(bad)
            precondition(decoded == nil, "Accepted a malformed code")
        }

        // Cards released after this table keep their place in the deck. A code
        // with no known card at all is still rejected.
        let absent: [UInt8] = [255, 255, 255, 127]
        let mixed = try catalog.decode(Data([0, 1, 2, 1, 7, 2, 8] + absent + [1] + absent.dropLast() + [126, 0]).base64EncodedString())
        precondition(mixed.unlisted == 3 && mixed.cards.count == 2 && mixed.cards.values.reduce(0, +) == 4)
        precondition((try? catalog.decode(Data([0, 1, 2, 1, 7, 1] + absent + [0, 0]).base64EncodedString())) == nil)
        precondition(full.unlisted == 0)

        let logs = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "/Applications/Hearthstone/Logs")
        let sessions = (try? FileManager.default.contentsOfDirectory(at: logs, includingPropertiesForKeys: nil)) ?? []
        var codes = Set<String>(), queueCount = 0
        for session in sessions {
            guard let raw = try? String(contentsOf: session.appendingPathComponent("Decks.log"), encoding: .utf8) else { continue }
            var queued = false
            for line in raw.split(whereSeparator: { $0.isNewline }) {
                if line.contains("Finding Game With Deck:") { queued = true }
                guard let tail = line.split(whereSeparator: { $0.isWhitespace }).last, tail.hasPrefix("AAE") else { continue }
                let deck = try catalog.decode(String(tail), name: "牌组")
                precondition(deck.name == "牌组")
                codes.insert(deck.code)
                if queued {
                    precondition(deck.cards.values.reduce(0, +) >= 30)
                    queued = false
                    queueCount += 1
                }
            }
        }
        print("Catalog passed. Local queue entries: \(queueCount), distinct codes: \(codes.count)")
    }
}
