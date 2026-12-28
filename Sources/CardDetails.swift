import Foundation

struct CardInfo: Codable, Equatable, Sendable {
    let text: String
    let attack: Int?
    let health: Int?
    let durability: Int?
    let armor: Int?
    let rarity: String? // FREE and absent rarities have no printed gem.
    var races: [String]? = nil
    // Only for cards that players can own, because effects pick from those.
    var set: String? = nil
    var classes: [String]? = nil // for a card shared by several classes
    var school: String? = nil
    var tags: [String]? = nil
    var runes: String? = nil // one letter per rune, e.g. BBF
}

/// A missing optional detail file must not interrupt tracking.
struct CardDetails: Sendable {
    /// Main thread only. AppState replaces it together with the card table.
    static var shared = CardDetails(url: nil)

    private let details: [String: CardInfo]

    init(url: URL?) {
        if let url, let data = try? Data(contentsOf: url, options: .mappedIfSafe),
           let index = try? JSONDecoder().decode([String: CardInfo].self, from: data) {
            details = index
        } else {
            details = [:]
        }
    }

    func lookup(_ card: Card) -> CardInfo? { details[card.id] }
    func text(_ id: String) -> String? { details[id]?.text }
}
