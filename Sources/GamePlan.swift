import Foundation

/// Earlier opponents of the same class who used much the same cards, and what else they had.
/// Only a hint: of the cards it named in the first 52 matches, about half were played later on.
struct Rival: Equatable {
    struct Likely: Equatable {
        let card: Card
        let count: Int // of those opponents
    }
    let count: Int
    let cards: [Likely]

    init?(_ data: MatchSnapshot, among past: [Match], details: CardDetails = .shared) {
        func own(_ data: MatchSnapshot) -> [Card] { data.plays.filter { $0.created != true && $0.card.dbfId != 0 }.map(\.card) + (data.shownFirst ?? []) }
        let seen = Set(own(data).map(\.name))
        guard seen.count > 1 else { return nil }
        var similar = 0, found: [String: Likely] = [:]
        for match in past where match.data.opponentClass == data.opponentClass && match.data.outcome != .playing {
            let cards = Dictionary(own(match.data).map { ($0.name, $0) }, uniquingKeysWith: { old, _ in old }), same = seen.intersection(cards.keys).count
            guard cards.count >= 4, same >= 2, same*2 >= seen.count else { continue }
            similar += 1
            for (name, card) in cards where !seen.contains(name) { found[name] = Likely(card: card, count: (found[name]?.count ?? 0)+1) }
        }
        let cards = found.values.filter { $0.count >= 2 && $0.count*2 >= similar }
            .sorted { ($1.count, $0.card.cost, $0.card.dbfId) < ($0.count, $1.card.cost, $1.card.dbfId) }
        guard similar >= 2, !cards.isEmpty else { return nil }
        (count, self.cards) = (similar, Array(cards.prefix(10)))
    }

    func text(_ details: CardDetails) -> String {
        "玩家以前遇到过 \(count) 个打法相近的对手，他们还打出过这些牌（只是参考，这个对手不一定带）：\n" + cards.map { one in
            let text = details.lookup(one.card).map { Related.oneLine($0.text) } ?? ""
            return "- \(one.card.name)（\(one.card.cost) 费，\(count) 个里有 \(one.count) 个用过）" + (text.isEmpty ? "" : "：" + text)
        }.joined(separator: "\n")
    }
}

/// What the opponent most likely plays, and how to win the whole match against that.
struct GamePlan: Equatable {
    enum Trust: String, Decodable { case sure = "很像", maybe = "可能", open = "还看不出" }
    struct Threat: Equatable {
        let card: String
        let advice: String
    }
    let deck: String // 任务牧师
    let trust: Trust
    let aim: String // how they win
    let threats: [Threat] // most of it still to come
    let plan: String
    let keep: String // what not to waste, empty if there is nothing
    let turn: Int // ours, at the time

    /// Nil unless there is a guess.
    var name: String? { trust == .open || deck.isEmpty || deck.contains("看不出") ? nil : deck }
}

extension GamePlan {
    /// Checks an answer. A card that the opponent can't have is left out.
    init(_ answer: Data, turn: Int, knows: (String) -> Bool) throws {
        struct Answer: Decodable {
            struct Threat: Decodable { let card, advice: String }
            let deck: String, trust: Trust, aim: String, threats: [Threat], plan, keep: String
        }
        guard let read = try? JSONDecoder().decode(Answer.self, from: answer) else { throw AdviceFault.malformed }
        func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        func bare(_ name: String) -> String { clean(name).trimmingCharacters(in: CharacterSet(charactersIn: "「」《》“”\"")) }
        deck = String(bare(read.deck).prefix(12))
        (trust, aim, plan) = (read.trust, clean(read.aim), clean(read.plan))
        guard !plan.isEmpty else { throw AdviceFault.malformed }
        var named: Set<String> = []
        threats = read.threats.compactMap { one in
            // Some names have quotation marks of their own.
            let name = knows(clean(one.card)) ? clean(one.card) : bare(one.card), advice = clean(one.advice).trimmingCharacters(in: ["。"])
            return !advice.isEmpty && knows(name) && named.insert(name).inserted ? Threat(card: name, advice: advice) : nil
        }.prefix(3).map { $0 }
        let rest = clean(read.keep)
        keep = ["无", "无。", "没有", "没有。"].contains(rest) ? "" : rest
        self.turn = turn
    }

    /// For the questions about each turn.
    var text: String {
        var parts = [name.map { "对手的卡组\(trust == .sure ? "很像" : "可能是")「\($0)」" } ?? "还看不出对手是什么卡组"]
        if !aim.isEmpty { parts.append("它这样赢：" + aim) }
        if !threats.isEmpty { parts.append("要防的牌：" + threats.map { "\($0.card)（\($0.advice)）" }.joined(separator: "、")) }
        parts.append("玩家整局的打法：" + plan)
        if !keep.isEmpty { parts.append("要留的牌：" + keep) }
        return "第 \(turn) 回合时对整局的判断（可能不准，和眼前的局面冲突时以眼前为准）：" + parts.map { $0.trimmingCharacters(in: ["。"]) }.joined(separator: "。") + "。"
    }

    // MARK: The question

    static let role = "你是炉石传说标准模式高手，擅长从对手打出的牌认出卡组，再定整局的打法。只根据给出的信息回答，不使用任何工具，直接给出最终结果。"
    /// Try it with real positions before changing a word.
    static func question(_ position: String, pool: String, rival: String?) -> String {
        """
        不要运行命令，不要读文件，不要上网，直接回答。你在帮一位炉石传说标准模式玩家看整局该怎么打，他正在对局中。这一次不用算本回合每一步怎么出，只判断对手大概率在玩什么卡组，再定玩家整局的打法。

        按这个顺序想：
        1. 对手的卡组：看开局公开的牌、套牌张数、任务（要做什么、做到第几个、奖励是什么），还有它在第几回合打出了哪些牌，再和后面「对手能用的职业牌」对照，看这些牌一般是为了配合什么。写了「非套牌自带」的不算线索。线索不够就老实说看不出，不要硬猜。
        2. 它靠什么赢：抢血、铺场、任务、某个组合，还是拖到后期。大约第几回合最危险，有任务的先看还差几步。
        3. 玩家怎么赢：看玩家的整副牌和现在的局面，想清楚这局该玩家抢攻，还是该先守住、拖到后面赢。两边谁更快，谁就该抢攻，慢的一边该先稳住场面。说清靠哪几张牌赢。
        4. 哪些牌不能随便用掉，要留给对手的什么牌或什么时候。

        只依据下面写出的卡牌文字，不要凭记忆补充卡牌效果。没有胜率数据，不要写胜率和百分比。用大白话，玩家不熟悉卡牌，提到牌时写全名，再用几个字说它做什么。

        回答：
        - deck：对手的卡组，不超过 8 个字，用它的核心打法加职业来叫，例如「任务牧师」「铺场圣骑士」。看不出就写「还看不出」。
        - trust：「很像」「可能」或「还看不出」。只有一两张线索时最多写「可能」。
        - aim：它靠什么赢、大约第几回合最危险，不超过 40 个字。
        - threats：最该防的牌，最多 3 张，选它还可能打出来的。card 写牌名，必须是下面出现过的牌。advice 用不超过 20 个字写怎么防。
        - plan：玩家整局的打法，不超过 80 个字。先说抢攻还是先守，再说靠什么赢。
        - keep：玩家的哪几张牌要留着、留到什么时候，不超过 40 个字。没有就写「无」。

        现在的局面：
        \(position)
        \(rival.map { "\n" + $0 + "\n" } ?? "")
        对手能用的职业牌（标准模式，格式是「牌名 费用类型攻击/生命（类型）：效果」。对手还可能带中立牌，这里没有列）：
        \(pool)
        """
    }
    static let shape = """
        {"type": "object", "additionalProperties": false, "required": ["deck", "trust", "aim", "threats", "plan", "keep"], "properties": {
          "deck": {"type": "string"}, "trust": {"type": "string", "enum": ["很像", "可能", "还看不出"]}, "aim": {"type": "string"},
          "threats": {"type": "array", "items": {"type": "object", "additionalProperties": false, "required": ["card", "advice"], "properties": {
            "card": {"type": "string"}, "advice": {"type": "string"}}}},
          "plan": {"type": "string"}, "keep": {"type": "string"}}}
        """
}

/// Asks what the opponent plays, as soon as they have shown enough of it, and again when they have shown much more.
/// That happens in their turn, so that it doesn't hold up the advice for ours. Main thread only.
final class Planner: ObservableObject {
    @Published private(set) var plan: GamePlan?
    var ask: Asker
    var book: CardBook?
    var past: () -> [Match] = { [] }
    /// How often it asks in one match, and how much more there has to be to go by each time.
    static let most = 3, steps = [2, 4, 5]
    /// Some decks play hardly any cards of their own. After this many turns, one more is enough.
    static let pause = 4
    private var match: String?
    private var count = 0
    private var known = 0, turn = 0 // when it asked last
    private var asked = 0 // tells apart an answer that comes too late
    private var stop: (() -> Void)?
    private var isPaused = false // because the next question would fail as well
    private var changes = 0 // of who gets the questions

    init(ask: @escaping Asker) { self.ask = ask }

    /// How much the opponent has shown. A quest, or a card that works from the start, says more than others.
    static func evidence(_ data: MatchSnapshot, _ details: CardDetails = .shared) -> Int {
        data.plays.filter { $0.created != true }.reduce(0) { $0 + (details.lookup($1.card)?.text.hasPrefix("任务") == true ? 2 : 1) } + 2*(data.shownFirst?.count ?? 0)
    }

    /// Call this with every change for as long as there is a position, and whenever the player asks for advice.
    /// `isWanted` is false if only a click may ask, or in our own turn.
    func follow(_ match: Match, _ position: Position, isWanted: Bool, details: CardDetails = .shared) {
        if match.id != self.match { forget() }
        self.match = match.id
        guard isWanted, !isPaused, stop == nil, count < Self.most, let book, HeroClass.name(match.data.opponentClass) != nil else { return }
        let now = Self.evidence(match.data, details), turn = max(1, match.data.turn)
        guard now >= known+Self.steps[count] || count > 0 && now > known && turn >= self.turn+Self.pause else { return }
        (known, self.turn, count, asked) = (now, turn, count+1, asked+1)
        let number = asked, before = changes, data = match.data, position = position.expected(details)
        let text = position.text(data, knowsDeck: match.deck != nil, details: details)
        let rival = Rival(data, among: past().filter { $0.id != match.id }, details: details)
        let question = GamePlan.question(text, pool: book.pool(of: data.opponentClass).joined(separator: "\n"), rival: rival?.text(details))
        stop = ask(Question(role: GamePlan.role, text: question, shape: GamePlan.shape, limit: 90, effort: "medium")) { [weak self] result in
            guard let self, asked == number else { return }
            stop = nil
            switch result {
            case .success(let answer):
                let theirs = position.theirs, rewards = theirs.quests?.compactMap { $0?.reward } ?? []
                let cards = data.plays.map(\.card) + (data.shownFirst ?? []) + (rival?.cards.map(\.card) ?? []) + theirs.board.map(\.card) + rewards
                let seen = Set(cards.map(\.name))
                if let new = try? GamePlan(answer, turn: turn, knows: { seen.contains($0) || book.allows($0, in: data.opponentClass) }) { plan = new }
            // Nobody waits for this. The advice for the turn tells what is wrong.
            case .failure(let failure): isPaused = failure.isLasting && changes == before // the one chosen since then may do better
            }
        }
    }
    /// Another AI or model was chosen, so the next question may work again.
    func goOn() { (changes, isPaused) = (changes+1, false) }
    func forget() {
        asked += 1
        stop?()
        (stop, match, count, known, turn, isPaused) = (nil, nil, 0, 0, 0, false)
        if plan != nil { plan = nil }
    }
}
