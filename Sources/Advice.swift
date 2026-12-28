import Foundation

/// Why an answer isn't shown.
enum AdviceFault: Error, Equatable {
    case malformed
    case stranger(String) // it uses a card that isn't there, or more often than it is there

    var text: String {
        switch self {
        case .malformed: return AskFailure.malformed.text
        case .stranger(let name): return "AI 用了手里或场上没有的牌「\(name.count > 12 ? name.prefix(12) + "…" : name)」，所以没有显示。可以再试一次。"
        }
    }
}

/// What Codex suggests for a turn. Only made from an answer that fits the position.
struct Advice: Equatable {
    struct Step: Equatable, Decodable {
        enum Action: String, Decodable {
            case play = "出牌", power = "英雄技能", minion = "随从攻击", hero = "英雄攻击", location = "使用地标"
        }
        let action: Action
        let card: String
        let target: String
        let cost: Int
        var effect: String
        var hand: Int? = nil // how many cards we hold after it at most. Answers from before 2026-12-28 don't say.

        /// Worth a mention, unless the effect already says who is hit.
        var aim: String? {
            let target = target.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !target.isEmpty, target != "无" else { return nil }
            let letters = Array(target)
            let words = target.contains("英雄") ? ["英雄", "对手剩", "打脸"] : letters.count < 2 ? [target] : (0..<letters.count-1).map { String(letters[$0...$0+1]) }
            return words.contains { effect.contains($0) } ? nil : target
        }
    }
    /// What to choose, if the game waited for that.
    struct Pick: Equatable {
        let choice: Int
        let entityID: Int
        let name: String
        let reason: String
    }
    let pick: Pick?
    let steps: [Step]
    let next: String
    let danger: String
    let note: String? // about the costs
    let turn: Int // ours, which it is for
    let isAhead: Bool // asked for while it was still the opponent's turn

    var total: Int { steps.reduce(0) { $0 + $1.cost } }
}

extension Advice {
    /// Checks an answer against the position that it was asked for.
    init(_ answer: Data, for position: Position, details: CardDetails = .shared) throws {
        struct Answer: Decodable {
            let pick, reason: String?
            let steps: [Step]
            let total_cost: Int
            let result, next_turn, watch_out: String
        }
        guard let read = try? JSONDecoder().decode(Answer.self, from: answer), read.steps.allSatisfy({ (0...50).contains($0.cost) }) else { throw AdviceFault.malformed }
        var hand = position.hand
        var minions = Set(position.mine.board.filter { !$0.isLocation }.map { Self.name(of: $0.card) })
        var locations = Set(position.mine.board.filter(\.isLocation).map { Self.name(of: $0.card) })
        // New minions can attack at once, but the answer has no fixed name for them.
        var summons = false
        func learn(_ cards: [Card]) { summons = summons || cards.contains { details.lookup($0)?.text.contains("召唤") == true } }
        if let choice = position.choice {
            guard let i = read.pick.flatMap({ Int($0) }), choice.options.indices.contains(i-1) else { throw AdviceFault.malformed }
            let one = choice.options[i-1], isAlone = choice.options.filter { $0.card.shownName == one.card.shownName }.count == 1
            pick = Pick(choice: choice.id, entityID: one.entityID, name: one.card.shownName + (isAlone ? "" : "（左起第 \(i) 张）"),
                        reason: (read.reason ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
            // It mostly comes to our hand, but some go straight to the board.
            if !choice.isTarget {
                hand.append(one)
                if one.kind == "MINION" { minions.insert(Self.name(of: one.card)) }
                learn([one.card] + [choice.source].compactMap { $0 })
            }
        } else { pick = nil }
        var isCheaper = false, isDearer = false, isSplit = false
        var spent = 0, hasMore = false // some cards give us mana
        for step in read.steps {
            let name = Self.plain(step.card)
            switch step.action {
            case .play:
                // Copies can differ in cost. Every card in hand can only be played once.
                var copies = hand.indices.filter { Self.name(of: hand[$0].card) == name }
                // A card in two halves only counts as one after what lies between them was played.
                if step.card.contains("拼回") || step.card.contains("拼合") {
                    let whole = copies.filter { hand[$0].half == nil }
                    if whole.isEmpty { isSplit = !copies.isEmpty } else { copies = whole }
                } else if step.card.contains("半"), case let halves = copies.filter({ hand[$0].half != nil }), !halves.isEmpty { copies = halves }
                guard let i = copies.first(where: { hand[$0].cost == step.cost }) ?? copies.min(by: { hand[$0].cost < hand[$1].cost }) else { throw AdviceFault.stranger(name) }
                let card = hand.remove(at: i)
                Position.join(&hand)
                if step.cost < card.cost { isCheaper = true }
                if step.cost > card.cost { isDearer = true }
                if card.price == 0 { spent += step.cost }
                if details.lookup(card.card)?.text.contains("法力水晶") == true { hasMore = true }
                if card.kind == "MINION" { minions.insert(name) }
                if card.kind == "LOCATION" { locations.insert(name) }
                learn([card.card])
            case .minion, .location:
                guard step.action == .location ? locations.contains(name) : minions.contains(name) || summons else { throw AdviceFault.stranger(name) }
                for unit in position.mine.board where Self.name(of: unit.card) == name { learn([unit.card] + unit.effects.flatMap { [$0.card, $0.source].compactMap { $0 } }) }
            case .power:
                let powers = position.mine.powers.map { Self.name(of: $0.card) }
                guard powers.contains(name) || name.hasSuffix("英雄技能") && !powers.isEmpty else { throw AdviceFault.stranger(name) }
                spent += step.cost
                learn(position.mine.powers.map(\.card))
            case .hero: learn([position.mine.weapon?.card].compactMap { $0 }) // there is only one hero, who gets called by class, name or weapon
            }
        }
        (turn, isAhead) = (position.turn, position.isAhead)
        steps = read.steps.map { step in
            guard let hand = step.hand, hand > position.handLimit ?? 10, !Self.warnings.contains(where: step.effect.contains) else { return step }
            var step = step
            step.effect = step.effect.trimmingCharacters(in: ["。", " "]) + "（可能爆牌）"
            return step
        }
        next = read.next_turn.trimmingCharacters(in: .whitespacesAndNewlines)
        danger = read.watch_out.trimmingCharacters(in: .whitespacesAndNewlines)
        note = isSplit ? "裂变牌还拼不回去" : spent > position.mana && !hasMore ? "可能不够费" : isDearer ? "途中费用有变" : isCheaper ? "途中有降费" : nil
    }

    /// Without quotation marks, and without something like （3/3） behind the name.
    static func name(of card: Card) -> String { plain(card.shownName) } // some have quotation marks of their own
    static func plain(_ name: String) -> String {
        let marks = CharacterSet(charactersIn: "「」《》“”\"").union(.whitespacesAndNewlines)
        // Halves and what they become go by many names.
        let whole = "(已经?)?(拼回|拼合|拼好)(完整)?", half = "[左右]半(张|边)?"
        let name = name.trimmingCharacters(in: marks)
            .replacingOccurrences(of: "^((\(whole)后?|完整|\(half))的|[左右]半张)(?=.)", with: "", options: .regularExpression)
            .replacingOccurrences(of: "(?<=.)([【\\[][^】\\]]*(拼|半张)[^】\\]]*[】\\]]|的?(\(whole)|[左右]半张))$", with: "", options: .regularExpression)
            .trimmingCharacters(in: marks)
        guard let end = name.firstIndex(where: { "（(".contains($0) }), end != name.startIndex else { return name }
        return name[..<end].trimmingCharacters(in: marks)
    }

    /// Whether we played something else. The order doesn't matter, and stopping halfway is fine.
    func isLeft(by played: [Card]) -> Bool {
        var rest = steps.filter { $0.action == .play }.map { Self.plain($0.card) }
        for card in played {
            guard let i = rest.firstIndex(of: Self.name(of: card)) else { return true }
            rest.remove(at: i)
        }
        return false
    }

    // MARK: The question

    /// How the answer itself says that a card is lost. Some cards have the same character in their name.
    private static let warnings = ["爆牌", "爆掉", "会爆", "不爆", "可能爆", "爆1", "爆一"]
    static let role = "你是炉石传说高手，帮玩家分析正在进行的对局。只根据给出的信息回答，不使用任何工具，直接给出最终结果。"
    /// Tried out with real positions on 2026-12-27. Try it again before changing a word.
    static func question(_ position: String, isAhead: Bool = false, isChoosing: Bool = false) -> String {
        """
        不要运行命令，不要读文件，不要上网，直接回答。你在帮一位炉石传说玩家分析当前局面，他正在对局中，时间很紧。只依据下面的信息，不要凭记忆补充卡牌效果。费用和伤害要算准，手里有几张就只能用几张。已经生效的效果和附加效果也要算进去。
        \(isAhead ? "\n现在还是对手的回合，请提前为玩家的下一个回合出主意。下面说的「本回合」都指玩家的这个回合。就算对手这回合可能打死玩家，也按玩家活下来的情况写出步骤，把危险写进 watch_out。\n" : "")\(isChoosing ? choosing : "")
        按这个顺序判断：先看本回合能不能打死对手，能就直接打死。不能，就看对手下回合会不会打死玩家，包括攻击、回合结束时的效果和手牌里可能有的伤害，有危险就先保命。都不是，再按整局的打法来选：该抢攻就多打对手的血，该先守就先稳住场面，要留的牌先留着，并想好接下来两个回合怎么接。局面最后写了对整局的判断就参考它，没写就自己看对手打出过的牌和玩家的牌库来判断。
        抽牌、发现和随机的结果事先不知道。要靠它们翻盘时就先用，effect 里写抽到哪张最好，后面的步骤写没抽到时怎么打，有用的法力不要空着。就算很可能活不下来，也要选活下来机会最大的打法。
        每一步都要数手牌：打出一张少 1 张，抽牌、发现、获取每张多 1 张，触发几次就加几次，可能抽到裂变牌就再多算 1 张。超过上限的牌会爆掉，所以抽牌前先打出本回合反正要用的便宜牌，腾出位置，再抽。实在避不开，就在 effect 里写明可能爆牌。打完后也要给下回合抽的牌留出位置。
        手牌里有裂变牌的半张时，先比较两种打法：分开打，要付两次费用；先把中间的牌打完再打拼回的那张，只付一次费用，两个效果和加成都在。局面里写了中间隔着哪些牌、来不来得及。打半张时，card 写「牌名（左半张）」或「牌名（右半张）」，打拼回的那张写「牌名（拼回）」。

        按顺序写出本回合每一步（steps）：card 写牌名、随从名或英雄技能名，target 写目标（没有就写「无」），cost 写实际花费，hand 写这一步做完后手里最多会有几张牌，按最坏的情况数，超过上限也照实写，effect 用不超过 25 个字写明造成的结果，比如谁剩几血、谁被打死。total_cost 是本回合总花费。
        result：本回合打完后的场面，不超过 50 个字。next_turn：下回合准备怎么打、留哪些牌，不超过 60 个字。watch_out：对手最可能的威胁，不超过 40 个字。用大白话。

        局面：
        \(position)
        """
    }

    private static let choosing = """

        玩家正停在一次选择上，局面里写了有哪几个可以选。先决定选哪个：pick 写它的编号，reason 用不超过 30 个字写为什么选它、比另外几个好在哪。先看选哪个能让玩家本回合打死对手，或者保住命；都不是，再看哪个和手牌、剩下的法力、牌库最配。
        steps 只写选完以后本回合还要做的事，按选了 pick 那个来写，不要把选择本身写进去。选到的牌如果进了手牌，费用够就可以用。没有要做的事，steps 就留空。

        """

    /// The form of the answer, as a JSON schema. `options` is how many there are to choose from.
    static func schema(options: Int = 0) -> String {
        guard options > 0 else { return schema }
        let numbers = (1...options).map { "\"\($0)\"" }.joined(separator: ", ")
        return schema.replacingOccurrences(of: "\"required\": [\"steps\"", with: "\"required\": [\"pick\", \"reason\", \"steps\"")
            .replacingOccurrences(of: "\"properties\": {\n  \"steps\"", with: "\"properties\": {\n  \"pick\": {\"type\": \"string\", \"enum\": [\(numbers)]}, \"reason\": {\"type\": \"string\"},\n  \"steps\"")
    }
    private static let schema = """
        {"type": "object", "additionalProperties": false, "required": ["steps", "total_cost", "result", "next_turn", "watch_out"], "properties": {
          "steps": {"type": "array", "items": {"type": "object", "additionalProperties": false, "required": ["action", "card", "target", "cost", "hand", "effect"], "properties": {
            "action": {"type": "string", "enum": ["出牌", "英雄技能", "随从攻击", "英雄攻击", "使用地标"]},
            "card": {"type": "string"}, "target": {"type": "string"}, "cost": {"type": "integer"}, "hand": {"type": "integer"}, "effect": {"type": "string"}}}},
          "total_cost": {"type": "integer"}, "result": {"type": "string"}, "next_turn": {"type": "string"}, "watch_out": {"type": "string"}}}
        """
}

/// The advice for this turn, or for the next one while the opponent plays. Asks after a click, once per click,
/// and in our turn also by itself if the player wants that. An answer stays until there is a new one or the match
/// is over. Main thread only.
final class Advisor: ObservableObject {
    /// `old` is the advice from before, which can be read until there is something new.
    enum State: Equatable {
        case idle
        case waiting(since: Date, old: Advice?)
        /// `isOld` when another turn has begun since, or we played something else.
        case ready(Advice, isOld: Bool)
        case left(Advice) // old as well, and it has been read
        case failed(String, old: Advice?)

        var advice: Advice? {
            switch self {
            case .idle: return nil
            case .ready(let advice, _), .left(let advice): return advice
            case .waiting(_, let old), .failed(_, let old): return old
            }
        }
    }
    /// What it asks about by itself
    private enum Cause: Equatable {
        case turn // ours has begun
        case choice(Int) // the game waits for us to choose
        case left // we played something else than advised

        /// How many seconds nothing may have changed. The log can stop in the middle of what belongs together,
        /// and whoever has just played something often goes on at once.
        var quiet: TimeInterval { self == .left ? 3 : 0.5 }
    }
    /// The time, which passes faster in a test
    struct Pace {
        var now: () -> Date = { .now }
        var later: (TimeInterval, @escaping () -> Void) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now()+$0, execute: $1) }
    }
    /// How often it asks again in one turn because we do something else, and how many seconds have to be left.
    /// An answer takes about ten, and whoever keeps going their own way has little use for more.
    static let most = 2, least: TimeInterval = 10

    /// A turn of either side, with everything that is known at the moment.
    private struct Moment {
        let match: Match
        let position: Position
        let turn: TimeInterval // when it began, because an extra turn has the same number

        init?(_ match: Match?) {
            guard let match, let position = match.data.position, let clock = match.data.clock else { return nil }
            (self.match, self.position, turn) = (match, position, clock.start)
        }
    }

    @Published private(set) var state = State.idle
    /// It's the opponent's turn, so that a click asks about our next one.
    @Published private(set) var isAhead = false
    /// The game waits for us to choose, and there is nothing about that yet, nor on its way. A click asks for it
    /// at any time, because there is no more than this turn to decide.
    @Published private(set) var isChoosing = false
    /// What was found out about the whole match. The questions about each turn tell that as well.
    let planner: Planner
    /// Whether it asks by itself in our turn. Otherwise only a click does, and in the opponent's turn always.
    var isAutomatic: Bool { didSet { if isAutomatic != oldValue { isPaused = false; plan() } } }
    var ask: Asker
    var pace = Pace()
    private var moment: Moment?
    private var match: String?
    private var turn: TimeInterval? // the last one that was seen
    private var asked = 0 // tells apart an answer that comes too late
    // When we asked, how many of our cards had been played, and what we had to choose from
    private var origin: (turn: TimeInterval, played: Int, choice: Int?) = (0, 0, nil)
    private var isReading = false, isRead = false // the newest advice
    private var stop: (() -> Void)?
    private var isEarly = false // that was asked in the opponent's turn
    // The early one goes on after our turn has begun, because its answer comes sooner than the new one's.
    private var spare: (number: Int, stop: () -> Void)?
    private var changed = Date.distantPast // the position
    private var planned: (cause: Cause, due: Date)?
    private var plans = 0 // tells apart one that was given up
    private var count = 0 // how often it asked again by itself in this turn
    private var isPaused = false // because the next question would fail as well
    private var changes = 0 // of who gets the questions

    init(isAutomatic: Bool = false, ask: @escaping Asker = Codex.ask, planner: Planner? = nil) {
        (self.isAutomatic, self.ask) = (isAutomatic, ask)
        self.planner = planner ?? Planner(ask: ask)
    }

    /// Whether there is something to ask about.
    var canAsk: Bool { moment != nil }
    /// Between two turns, there can be nothing to ask about for some seconds. What is there or on its way stays, and a click does nothing.
    var isShown: Bool { canAsk || state != .idle }

    /// Call this with every change in the match, and with nil after it or when this is switched off.
    func follow(_ match: Match?) {
        guard let match, match.data.outcome == .playing else { return forget() }
        if match.id != self.match { forget() }
        self.match = match.id
        guard let new = Moment(match) else {
            // A rewind lists everything anew. In the middle of that, there is no position for a moment, but still the same turn.
            if match.data.clock?.start != turn { moment = nil }
            review()
            return
        }
        let isNew = turn != nil && turn != new.turn
        if turn != new.turn { count = 0 }
        if turn != new.turn || moment?.position != new.position { changed = pace.now() }
        (moment, turn) = (new, new.turn)
        if isAhead != new.position.isAhead { isAhead = new.position.isAhead }
        planner.follow(match, new.position, isWanted: isAutomatic && !isPaused && isAhead)
        switch state {
        case .ready(let advice, _): show(advice)
        // Whoever wanted to know why has seen it by now. But it has to tell why it no longer asks by itself.
        case .failed(_, let old) where isNew && !(isAutomatic && isPaused): state = old.map(State.left) ?? .idle
        case .idle, .waiting, .left, .failed: break
        }
        review()
    }

    private func review() {
        var isNew = false
        if let choice = moment?.position.choice {
            switch state {
            case .waiting, .ready: isNew = choice.id != origin.choice
            case .idle, .left, .failed: isNew = true
            }
        }
        if isChoosing != isNew { isChoosing = isNew }
        plan()
    }

    /// Why to ask now without a click. The same thing asks only once.
    private var cause: Cause? {
        guard isAutomatic, !isPaused, let moment, !moment.position.isAhead else { return nil }
        if let choice = moment.position.choice { return choice.id == origin.choice ? nil : .choice(choice.id) }
        guard moment.position.canAct else { return nil }
        if moment.turn != origin.turn { return .turn }
        switch state {
        case .left, .ready(_, isOld: true): return count < Self.most ? .left : nil
        case .idle, .waiting, .ready, .failed: return nil
        }
    }
    private func plan() {
        guard let cause else {
            if planned != nil { planned = nil; plans += 1 }
            return
        }
        let due = changed.addingTimeInterval(cause.quiet)
        guard planned?.cause != cause || planned?.due != due else { return }
        planned = (cause, due)
        plans += 1
        let number = plans
        pace.later(max(0, due.timeIntervalSince(pace.now()))) { [weak self] in
            guard let self, plans == number, self.cause == cause, let clock = moment?.match.data.clock else { return }
            // Also not for a match that was never finished, which looks as if it went on.
            let now = pace.now(), left = clock.end(near: now).timeIntervalSince(now)
            guard left >= Self.least, left <= clock.length+5 else { return }
            if cause == .left { count += 1 }
            send()
        }
    }

    /// Another AI or model was chosen, so the next question may work again.
    func goOn() {
        changes += 1
        planner.goOn()
        guard isPaused else { return }
        isPaused = false
        plan()
    }

    /// The pointer opened what there is to read, and left it again. Advice that nobody has read yet still counts
    /// as new when the turn changes, because one asked for early mostly comes that late. Nothing changes under the pointer.
    func beginReading() { isReading = true }
    func endReading() {
        guard isReading else { return }
        (isReading, isRead) = (false, true)
        if case .ready(let advice, isOld: true) = state { state = .left(advice) }
    }

    /// The button. While it waits or has something new to show, a click does nothing.
    func click(details: CardDetails = .shared) {
        switch state {
        case .waiting, .ready: guard isChoosing else { return }
        case .idle, .left, .failed: break
        }
        send(details: details)
        if let moment { planner.follow(moment.match, moment.position, isWanted: true, details: details) }
    }

    private func send(details: CardDetails = .shared) {
        guard let moment else { return }
        spare?.stop()
        spare = nil
        if let stop {
            // Any other one doesn't know what has changed since.
            if isEarly, !moment.position.isAhead, moment.position.choice == nil { spare = (asked, stop) } else { stop() }
        }
        stop = nil
        asked += 1
        isEarly = moment.position.isAhead
        let number = asked, before = changes, data = moment.match.data, position = moment.position.expected(details)
        origin = (moment.turn, data.ownPlays?.count ?? 0, position.choice?.id)
        state = .waiting(since: .now, old: state.advice)
        review()
        let text = position.text(data, knowsDeck: moment.match.deck != nil, details: details, lethal: Lethal(data.combat, text: details.text), plan: planner.plan?.text)
        stop = ask(Question(role: Advice.role, text: Advice.question(text, isAhead: position.isAhead, isChoosing: position.choice != nil),
                            shape: Advice.schema(options: position.choice?.options.count ?? 0), limit: 60, effort: "medium", isUrgent: true)) { [weak self] result in
            guard let self else { return }
            if spare?.number == number {
                spare = nil
                guard let early = try? Advice(result.get(), for: position, details: details) else { return }
                switch state {
                case .waiting(let since, _): state = .waiting(since: since, old: early)
                case .failed(let reason, _): state = .failed(reason, old: early)
                case .idle, .ready, .left: break
                }
                return
            }
            guard asked == number else { return }
            stop = nil
            do {
                let advice = try Advice(result.get(), for: position, details: details)
                (isReading, isRead, isPaused) = (false, false, false)
                spare?.stop()
                spare = nil
                show(advice)
            }
            catch {
                isPaused = (error as? AskFailure)?.isLasting == true && changes == before // the one chosen since then may do better
                state = .failed((error as? AskFailure)?.text ?? (error as? AdviceFault)?.text ?? AskFailure.unclear.text, old: state.advice)
            }
            review()
        }
    }

    private func show(_ advice: Advice) {
        let played = (moment?.match.data.ownPlays ?? []).dropFirst(origin.played).map(\.card)
        // We chose something else, or a rewind took the choice back.
        let isOther = advice.pick.map { pick in
            guard let choice = moment?.position.choices?.first(where: { $0.id == pick.choice }) else { return true }
            return choice.taken?.isEmpty == false && choice.taken?.contains(pick.entityID) == false
        } ?? false
        let isOld = turn != origin.turn || advice.isLeft(by: played) || isOther
        let new = isOld && isRead && !isReading ? State.left(advice) : .ready(advice, isOld: isOld)
        if state != new { state = new }
    }

    private func forget() {
        asked += 1
        stop?()
        spare?.stop()
        (stop, spare, moment, match, turn) = (nil, nil, nil, nil, nil)
        (isReading, isRead, isPaused) = (false, false, false)
        (origin, count) = ((0, 0, nil), 0)
        planner.forget()
        if state != .idle { state = .idle }
        if isAhead { isAhead = false }
        if isChoosing { isChoosing = false }
        plan()
    }
}
