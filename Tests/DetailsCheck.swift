import Foundation

@main
struct DetailsCheck {
    static func main() throws {
        let table = URL(fileURLWithPath: "Resources/cards.tsv")
        let catalog = try Catalog(url: table)
        let index = CardDetails(url: URL(fileURLWithPath: "Resources/details.json"))
        func info(_ id: String) -> CardInfo {
            guard let card = catalog.card(id: id), let detail = index.lookup(card) else {
                preconditionFailure("Missing card details for \(id)")
            }
            return detail
        }

        let map = info("TLC_464")
        precondition(catalog.card(id: "TLC_464")?.name == "登山地图")
        precondition(map.text.hasPrefix("发现一张") && map.text.hasSuffix("从其余选项中选择一张。"))
        precondition(map.attack == nil && map.health == nil && map.durability == nil)
        let location = info("JAIL_987")
        precondition(catalog.card(id: "JAIL_987")?.name == "安保盲区")
        precondition(location.durability == 3 && location.health == nil && location.text.contains("锁入"))
        let weapon = info("BE_349")
        precondition(weapon.attack == 2 && weapon.durability == 2 && weapon.health == nil)
        let minion = info("JAIL_800")
        precondition(minion.attack == 6 && minion.health == 7 && minion.durability == nil)
        precondition(weapon.rarity == "COMMON" && map.rarity == "RARE")
        precondition(location.rarity == "EPIC" && minion.rarity == "LEGENDARY")
        // Same name, different prints. The Coin has no rarity at all.
        precondition(info("CS2_029").rarity == "FREE" && info("CORE_CS2_029").rarity == "COMMON")
        precondition(info("GAME_005").rarity == nil)
        precondition(info("ICC_064").text.contains("：\n对所有随从造成\n1点伤害"))
        precondition(info("TIME_215").text.contains("造成1点伤害"))
        precondition(info("CATA_561").text.hasPrefix("兆示。"))
        precondition(!info("JAIL_735").text.contains("已就绪"))

        // Fields for the lists of related cards. Only collectible cards have a set.
        precondition(map.set == "THE_LOST_CITY" && info("CORE_EX1_059").tags?.contains("BATTLECRY") == true)
        precondition(info("END_001").classes == ["DEATHKNIGHT", "ROGUE"] && map.classes == nil)
        precondition(info("EDR_817").runes == "BB" && info("TIME_215").school == "NATURE")
        precondition(info("CATA_565t").set == nil && info("BE_044").races == ["MECHANICAL", "BEAST"])

        let rows = try String(contentsOf: table, encoding: .utf8).split(separator: "\n")
        let markup = CharacterSet(charactersIn: "<>$#@{}")
        for line in rows {
            let id = String(line.prefix { $0 != "\t" })
            let text = info(id).text
            precondition(text.rangeOfCharacter(from: markup) == nil && !text.contains("[x]"), id)
        }
        print("Card details passed. Checked \(rows.count) entries.")
    }
}
