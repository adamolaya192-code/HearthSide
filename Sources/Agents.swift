import Foundation

/// What a question is for. Each has a model of its own.
enum AIUse: String, CaseIterable {
    case counter, advice
    var name: String { self == .counter ? "AI 克制" : "对局分析" }
}

/// One that the player can choose.
struct AIModel: Equatable, Codable {
    let id: String // what the program calls it
    let name: String
    var hasFast = false // can be told to hurry, for more of the allowance

    static let usual = AIModel(id: "gpt-6.3-astra", name: "GPT-6.3-Astra", hasFast: true)
    /// Claude Code has no list to ask for. These names always stand for the newest one that it knows.
    static let claude = [AIModel(id: "opus", name: "Claude Opus"), AIModel(id: "sonnet", name: "Claude Sonnet"),
                         AIModel(id: "haiku", name: "Claude Haiku"), AIModel(id: "fable", name: "Claude Fable")]

    /// Its kind, e.g. astra. New versions of the same kind have the same strengths.
    var family: String { id.split(separator: "-").last.map(String.init) ?? id }
    /// What its makers say about it, in our words. Nothing for a kind that came out later than this app.
    var note: String? {
        switch family {
        case "astra": return "能力最强"
        case "sol": return "官方说更快，适合日常"
        case "luna": return "官方说又快又省额度，适合简单的问题"
        case "terra": return "擅长看图和操作电脑，这里用不上"
        case "opus": return "能力强"
        case "sonnet": return "比 Opus 快，也更省额度"
        case "haiku": return "最快最省，适合简单的问题"
        case "fable": return "能力最强，也最费额度"
        default: return nil
        }
    }
}

/// Which AIs there are on this Mac, which one the player wants, and how long each took. Main thread only.
final class AgentDesk: ObservableObject {
    enum State: Equatable { case ready, signedOut, missing, unknown }
    /// Where to look. Checks put something else there.
    struct Places {
        var codex: () -> URL? = { Codex.place.program }
        var claude: () -> URL? = { Claude.place.program }
        var apps = ["/Applications", FileManager.default.homeDirectoryForCurrentUser.path + "/Applications"]
    }

    @Published private(set) var states: [Agent: State] = [:] // empty until the first look
    @Published private(set) var models: [Agent: [AIModel]] = [.codex: [.usual], .claude: AIModel.claude] // the best first
    /// On this Mac as well, but there is no way yet to ask them.
    @Published private(set) var others: [String] = []
    @Published private(set) var isLooking = false
    @Published private(set) var agent: Agent
    @Published private var chosen: [String: String] // models by agent and use
    @Published private var times: [String: [Double]] // seconds that the last answers took, by agent, use and model
    var changed: ((AIUse) -> Void)? // the choice for it, after which a question that kept failing may work

    private let store: UserDefaults, places: Places
    private let askers: [Agent: Asker]
    private var looks = 0
    private var expected: [AIUse: Double?] = [:] // seconds, for the question on its way or the last one, nil if nobody knows

    init(store: UserDefaults = .standard, places: Places = Places(), askers: [Agent: Asker] = [.codex: Codex.ask, .claude: Claude.ask]) {
        (self.store, self.places, self.askers) = (store, places, askers)
        agent = store.string(forKey: "aiAgent").flatMap(Agent.init) ?? .codex
        chosen = store.dictionary(forKey: "aiModels") as? [String: String] ?? [:]
        times = store.dictionary(forKey: "aiTimes") as? [String: [Double]] ?? [:]
        // Without the last list, nobody would know after a restart that the chosen model can be told to hurry.
        if let list = store.data(forKey: "aiList").flatMap({ try? JSONDecoder().decode([AIModel].self, from: $0) }), !list.isEmpty { models[.codex] = list }
    }

    // MARK: The choice

    func choose(_ agent: Agent) {
        guard states[agent] == .ready, agent != self.agent else { return }
        self.agent = agent
        store.set(agent.rawValue, forKey: "aiAgent")
        AIUse.allCases.forEach { changed?($0) }
    }
    func choose(_ model: AIModel, for use: AIUse) {
        guard model != self.model(for: use) else { return }
        chosen[agent.rawValue+"."+use.rawValue] = model.id
        store.set(chosen, forKey: "aiModels")
        changed?(use)
    }
    /// The chosen one, even if the program no longer lists it. Then asking tells why it doesn't work.
    func model(for use: AIUse) -> AIModel {
        let list = models[agent] ?? []
        guard let id = chosen[agent.rawValue+"."+use.rawValue] else { return agent == .codex ? list.first { $0.id == AIModel.usual.id } ?? .usual : AIModel.claude[0] }
        return list.first { $0.id == id } ?? AIModel(id: id, name: Self.title(id))
    }
    /// The program lists others, but not this one.
    func isGone(_ model: AIModel) -> Bool { states[agent] == .ready && models[agent]?.contains { $0.id == model.id } == false }
    func label(for use: AIUse) -> String { agent.app + " · " + model(for: use).name }

    /// The newest of each useful kind, and the one in use. The rest are older, or made for something else.
    func shown(for use: AIUse) -> (few: [AIModel], rest: [AIModel]) {
        let list = models[agent] ?? [], mine = model(for: use)
        guard agent == .codex else { return (list, []) }
        var kinds: Set<String> = [], few: [AIModel] = []
        for model in list where model.id == mine.id || ["astra", "sol", "luna"].contains(model.family) && !kinds.contains(model.family) {
            kinds.insert(model.family)
            few.append(model)
        }
        if !few.contains(where: { $0.id == mine.id }) { few.append(mine) }
        return (few, list.filter { model in !few.contains { $0.id == model.id } })
    }

    // MARK: Asking

    /// `isTimed` is false for a question of another kind, which would spoil the times that are shown.
    func asker(_ use: AIUse, isTimed: Bool = true) -> Asker {
        { [weak self] question, done in
            guard let self, let ask = askers[agent] else { return {} }
            let model = model(for: use), key = key(model, use), begun = Date()
            var question = question
            question.model = model.id
            question.isUrgent = question.isUrgent && model.hasFast
            if isTimed { expected.updateValue(time(model, for: use)?.seconds, forKey: use) }
            return ask(question) { [weak self] result in
                if isTimed, case .success = result { self?.keep(Date().timeIntervalSince(begun), key) }
                done(result)
            }
        }
    }
    private func key(_ model: AIModel, _ use: AIUse) -> String { [agent.rawValue, use.rawValue, model.id].joined(separator: ".") }
    private func keep(_ time: Double, _ key: String) {
        times[key] = Array(((times[key] ?? []) + [time]).suffix(15))
        store.set(times, forKey: "aiTimes")
    }
    /// Tried on 2026-12-27 and 2026-12-28, for whoever has no times of their own yet..
    static let tried: [String: Double] = ["codex.advice.gpt-6.3-astra": 12, "codex.advice.gpt-6.2-sol": 27, "codex.advice.gpt-6-luna": 12, "codex.counter.gpt-6.3-astra": 60,
                                          "codex.counter.gpt-6.2-sol": 116, "codex.counter.gpt-6-luna": 48]
    /// What came of it says more than the makers do. Only for the models that were tried themselves.
    private static let seen = ["codex.advice.gpt-6.3-astra": "能力最强，实测答得最稳", "codex.advice.gpt-6.2-sol": "实测慢一倍，打法和 Astra 差不多",
                               "codex.advice.gpt-6-luna": "省额度，但实测容易出错",
                               "codex.counter.gpt-6.2-sol": "实测慢一倍，讲得一样细", "codex.counter.gpt-6-luna": "实测更快，省额度，讲得简单些"]
    func note(_ model: AIModel, for use: AIUse) -> String? {
        if isGone(model) { return "已经不能用了，请换一个" }
        if let seen = Self.seen[key(model, use)] { return seen }
        return models[agent]?.first { $0.family == model.family }?.id == model.id ? model.note : "较早的版本"
    }
    /// In the middle of the last ones, and whether they are the player's own.
    func time(_ model: AIModel, for use: AIUse) -> (seconds: Double, isOwn: Bool)? {
        let key = key(model, use)
        if let own = times[key]?.sorted(), !own.isEmpty { return (own[own.count/2], true) }
        return Self.tried[key].map { ($0, false) }
    }
    /// How long the question on its way takes, even if another model was chosen since then.
    func wait(for use: AIUse) -> Double? {
        if let known = expected[use] { return known }
        return time(model(for: use), for: use)?.seconds
    }

    // MARK: Looking around

    /// Asks each program whether somebody is signed in, and Codex for its models. Sends no question. Takes less than a second.
    func look() {
        looks += 1
        let number = looks, (codex, claude, apps) = (places.codex(), places.claude(), places.apps)
        isLooking = true
        DispatchQueue.global(qos: .userInitiated).async {
            var found: [Agent: State] = [:], list: [AIModel] = []
            let group = DispatchGroup(), gate = NSLock()
            for (agent, program, words) in [(Agent.codex, codex, ["login", "status"]), (.claude, claude, Claude.login)] {
                DispatchQueue.global(qos: .userInitiated).async(group: group) {
                    let state = program.map { Self.run($0, words, agent == .claude ? Claude.environment : nil).map { $0.status == 0 ? State.ready : .signedOut } ?? .unknown } ?? .missing
                    gate.withLock { found[agent] = state }
                }
            }
            if let codex {
                DispatchQueue.global(qos: .userInitiated).async(group: group) {
                    let read = [["debug", "models"], ["debug", "models", "--bundled"]].lazy
                        .compactMap { Self.run(codex, $0) }.filter { $0.status == 0 }.map { Self.read($0.output) }.first { !$0.isEmpty }
                    gate.withLock { list = read ?? [] }
                }
            }
            group.wait()
            let others = [("DeepSeek Harness", "DeepSeek Harness"), ("Cursor", "Cursor"), ("Antigravity", "Antigravity")]
                .filter { name, _ in apps.contains { FileManager.default.fileExists(atPath: "\($0)/\(name).app") } }.map(\.1)
            DispatchQueue.main.async {
                guard number == self.looks else { return }
                self.states = found
                if !list.isEmpty {
                    self.models[.codex] = list
                    self.store.set(try? JSONEncoder().encode(list), forKey: "aiList")
                }
                self.others = others
                self.isLooking = false
            }
        }
    }
    /// The models that Codex shows to players itself.
    static func read(_ list: Data) -> [AIModel] {
        struct List: Decodable {
            struct Model: Decodable {
                let slug: String, display_name, visibility: String?, priority: Int?, additional_speed_tiers: [String]?
            }
            let models: [Model]
        }
        guard let list = try? JSONDecoder().decode(List.self, from: list) else { return [] }
        return list.models.filter { $0.visibility == "list" }.enumerated()
            .sorted { ($0.element.priority ?? .max, $0.offset) < ($1.element.priority ?? .max, $1.offset) }
            .map { AIModel(id: $0.element.slug, name: $0.element.display_name ?? title($0.element.slug), hasFast: $0.element.additional_speed_tiers?.contains("fast") == true) }
    }
    private static func title(_ id: String) -> String {
        id.split(separator: "-").map { $0 == "gpt" ? "GPT" : $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: "-")
    }
    /// Its answer, or nil if it can't be started or takes too long. Always comes back, whatever the program does.
    private static func run(_ program: URL, _ words: [String], _ environment: [String: String]? = nil, limit: Double = 8) -> (status: Int32, output: Data)? {
        final class Heard { var data = Data() }
        let process = Process(), pipe = Pipe(), heard = Heard(), ended = DispatchSemaphore(value: 0), read = DispatchSemaphore(value: 0)
        (process.executableURL, process.arguments) = (program, words)
        (process.standardInput, process.standardOutput, process.standardError) = (FileHandle.nullDevice, pipe, FileHandle.nullDevice)
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        if let environment { process.environment = environment }
        process.terminationHandler = { _ in ended.signal() }
        guard (try? process.run()) != nil else { return nil }
        Thread.detachNewThread {
            heard.data = pipe.fileHandleForReading.readDataToEndOfFile()
            read.signal()
        }
        guard ended.wait(timeout: .now()+limit) == .success else {
            process.terminate()
            if ended.wait(timeout: .now()+1) != .success { kill(process.processIdentifier, SIGKILL) }
            return nil
        }
        // Something that it left behind can keep the output open.
        return (process.terminationStatus, read.wait(timeout: .now()+2) == .success ? heard.data : Data())
    }
}
