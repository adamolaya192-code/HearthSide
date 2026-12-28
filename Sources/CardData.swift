import Foundation

/// Where a card table came from. `tag` also names the image caches, so new data
/// never shows card faces downloaded for an older balance patch.
struct CardSource: Codable, Equatable {
    let tag: String
    let etag: String
    let modified: Date

    /// Compression marks the same table as weak (W/"…"). That isn't a new version.
    var version: String { Self.version(etag) }
    static func version(_ etag: String) -> String {
        (etag.hasPrefix("W/") ? String(etag.dropFirst(2)) : etag).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }
}

/// The app ships with a card table and can replace it with a newer public one.
/// Conversion rules must match Tools/update_cards.py; CardDataCheck compares both.
enum CardData {
    struct Package {
        let folder: URL
        let source: CardSource
        var cards: URL { folder.appendingPathComponent("cards.tsv") }
        var details: URL { folder.appendingPathComponent("details.json") }

        init?(_ folder: URL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("source.json")),
                  let source = try? decoder.decode(CardSource.self, from: data) else { return nil }
            self.folder = folder
            self.source = source
        }
    }

    static let latest = URL(string: "https://api.hearthstonejson.com/v1/latest/zhCN/cards.json")!
    static var downloads: URL { Paths.support.appendingPathComponent("cards") }

    /// Newest first. A later app release can carry fresher data than an old download.
    static func available(bundle: URL? = Bundle.main.resourceURL, downloads: URL = downloads) -> [Package] {
        [bundle.flatMap(Package.init), Package(downloads)].compactMap { $0 }
            .sorted { $0.source.modified > $1.source.modified }
    }

    // MARK: Conversion

    private struct Record: Decodable {
        let id: String
        let dbfId: Int
        let name: String
        let cost: Int?
        let cardClass: String?
        let type: String?
        let text: String?
        let attack: Int?
        let health: Int?
        let durability: Int?
        let armor: Int?
        let rarity: String?
        let races: [String]?
        let set: String?
        let collectible: Bool?
        let classes: [String]?
        let spellSchool: String?
        let mechanics: [String]?
        let runeCost: Runes?
    }
    private struct Runes: Decodable {
        let blood: Int?
        let frost: Int?
        let unholy: Int?
        var letters: String {
            [("B",blood),("F",frost),("U",unholy)].map { String(repeating: $0.0, count: $0.1 ?? 0) }.joined()
        }
    }
    /// One malformed entry must not discard the other thirty thousand.
    private struct Lenient: Decodable {
        let record: Record?
        init(from decoder: Decoder) throws { record = try? Record(from: decoder) }
    }

    private static let status = try! NSRegularExpression(pattern: #"@(?=<[bi]>)|(?<=[。！])0(?=[^回\d])"#)
    private static let markup = try! NSRegularExpression(pattern: #"\[x\]|</?[bi]>|>/b>"#, options: .caseInsensitive)
    private static let amount = try! NSRegularExpression(pattern: #"[$#]+[ad]?"#)
    private static let variable = try! NSRegularExpression(pattern: #"\{\d+\}|@"#)

    private static func replace(_ pattern: NSRegularExpression, in text: String, with value: String) -> String {
        pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: value)
    }

    /// Keep printed text, not live-game status alternatives or formatting tags.
    static func effect(_ source: String) -> String {
        if source.contains("[DNT]") || source.contains("#EXPANDLIST(") { return "" }
        var text = source
        if let hit = status.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(hit.range, in: text) { text = String(text[..<range.lowerBound]) }
        text = replace(markup, in: text, with: "")
        text = replace(amount, in: text, with: "")
        text = text.replacingOccurrences(of: "兆示{0}", with: "兆示")
            .replacingOccurrences(of: "{0}的青玉魔像", with: "青玉魔像")
            .replacingOccurrences(of: "{0}。{1}。", with: "")
        if text.replacingOccurrences(of: "\n", with: "").contains("白银之手新兵") {
            text = text.replacingOccurrences(of: "{0}", with: "1/1")
        }
        text = replace(variable, in: text, with: "X")
        return text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func info(_ card: Record) -> CardInfo {
        var health = card.health, durability = card.durability
        // Weapons and locations carry their uses in the health field.
        if ["WEAPON", "LOCATION"].contains(card.type), let uses = health {
            if (durability ?? 0) == 0 { durability = uses }
            health = nil
        }
        var info = CardInfo(text: effect(card.text ?? ""), attack: card.attack, health: health,
                            durability: durability, armor: card.armor, rarity: card.rarity, races: card.races)
        if card.collectible == true, card.set != "HERO_SKINS" {
            info.set = card.set
            info.classes = card.classes
            info.school = card.spellSchool
            info.tags = card.mechanics
            info.runes = card.runeCost?.letters
        }
        return info
    }

    static func convert(_ json: Data) throws -> (table: String, details: [String: CardInfo]) {
        guard let records = try? JSONDecoder().decode([Lenient].self, from: json) else {
            throw LocalError("下载的卡牌数据无法识别，已保留原来的数据。")
        }
        var numbers = Set<Int>(), rows: [String] = [], details: [String: CardInfo] = [:]
        for card in records.compactMap(\.record).sorted(by: { $0.dbfId < $1.dbfId }) {
            let fields = [card.id, String(card.dbfId), card.name, String(card.cost ?? 0), card.cardClass ?? "", card.type ?? ""]
            guard card.dbfId > 0, !card.id.isEmpty, !card.name.isEmpty, details[card.id] == nil,
                  !fields.contains(where: { $0.contains { $0 == "\t" || $0.isNewline } }),
                  numbers.insert(card.dbfId).inserted else { continue }
            rows.append(fields.joined(separator: "\t"))
            details[card.id] = info(card)
        }
        return (rows.joined(separator: "\n") + "\n", details)
    }

    // MARK: Update

    /// Build and verify a complete copy first. The table in use changes in one step.
    static func install(_ json: Data, etag: String, modified: Date, to folder: URL = downloads,
                        minimum: Int = 30000) throws -> Package {
        let files = FileManager.default
        let (table, details) = try convert(json)
        guard details.count >= minimum else { throw LocalError("下载的卡牌数据不完整，已保留原来的数据。") }
        let parent = folder.deletingLastPathComponent()
        let draft = parent.appendingPathComponent("cards-" + UUID().uuidString)
        try files.createDirectory(at: draft, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: draft) }
        try Data(table.utf8).write(to: draft.appendingPathComponent("cards.tsv"))
        try JSONEncoder().encode(details).write(to: draft.appendingPathComponent("details.json"))
        let digest = String(CardSource.version(etag).filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(12))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let tag = digest.isEmpty ? String(Int(modified.timeIntervalSince1970)) : digest
        try encoder.encode(CardSource(tag: tag, etag: etag, modified: modified))
            .write(to: draft.appendingPathComponent("source.json"))
        _ = try Catalog(url: draft.appendingPathComponent("cards.tsv"))
        if files.fileExists(atPath: folder.path) { _ = try files.replaceItemAt(folder, withItemAt: draft) }
        else { try files.moveItem(at: draft, to: folder) }
        guard let package = Package(folder) else { throw LocalError("卡牌数据保存失败，请检查磁盘空间。") }
        return package
    }

    /// Completes with nil when the data in use is already the newest.
    static func update(from current: CardSource, to folder: URL = downloads,
                       completion: @escaping (Result<Package?, Error>) -> Void) {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 120
        var request = URLRequest(url: latest)
        request.setValue(current.etag, forHTTPHeaderField: "If-None-Match")
        let session = URLSession(configuration: config)
        session.dataTask(with: request) { data, response, _ in
            completion(Result {
                guard let http = response as? HTTPURLResponse else { throw LocalError("无法连接卡牌数据服务，请稍后再试。") }
                if http.statusCode == 304 { return nil }
                guard http.statusCode == 200, let data, data.count < 80_000_000 else {
                    throw LocalError("卡牌数据服务暂时不可用，请稍后再试。")
                }
                let etag = http.value(forHTTPHeaderField: "Etag") ?? ""
                let clock = DateFormatter()
                clock.locale = Locale(identifier: "en_US_POSIX")
                clock.timeZone = TimeZone(identifier: "GMT")
                clock.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
                let modified = http.value(forHTTPHeaderField: "Last-Modified").flatMap(clock.date) ?? Date()
                guard CardSource.version(etag) != current.version, modified > current.modified else { return nil }
                return try install(data, etag: etag, modified: modified, to: folder)
            })
        }.resume()
        session.finishTasksAndInvalidate()
    }
}
