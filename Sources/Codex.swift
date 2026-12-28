import Foundation

/// Something to ask an AI. Whoever passes it on knows nothing about its subject.
struct Question {
    var role: String // who the AI is, in place of the long instructions that it comes with
    var text: String
    var shape: String // of the answer, as a JSON schema
    var limit: TimeInterval // for the whole answer, in seconds
    var effort = "high" // how long it thinks: low, medium, high
    var model = "gpt-6.3-astra"
    var isUrgent = false // answered faster, but costs more of the allowance
}

/// Somebody's program on this Mac that passes a question on, with the player's own login and allowance.
enum Agent: String, CaseIterable {
    case codex, claude

    var app: String { self == .codex ? "ChatGPT" : "Claude Code" } // what the player has to install and sign in to
    var company: String { self == .codex ? "OpenAI" : "Anthropic" } // who gets to read the question
    var allowance: String { self == .codex ? "ChatGPT 额度" : "Claude 额度" }
}

/// Why there is no answer. `text` is for the player. `malformed` is also for whoever asked and
/// finds that the answer doesn't fit.
struct AskFailure: Error, Equatable {
    enum Kind: Equatable { case missing, signedOut, usedUp(until: String?), offline, busy, late, outdated, gone, malformed, unclear }
    let kind: Kind
    var agent = Agent.codex

    static let missing = AskFailure(kind: .missing), signedOut = AskFailure(kind: .signedOut), offline = AskFailure(kind: .offline)
    static let busy = AskFailure(kind: .busy), late = AskFailure(kind: .late), outdated = AskFailure(kind: .outdated)
    static let gone = AskFailure(kind: .gone), malformed = AskFailure(kind: .malformed), unclear = AskFailure(kind: .unclear)
    static func usedUp(until time: String?) -> AskFailure { AskFailure(kind: .usedUp(until: time)) }
    func by(_ agent: Agent) -> AskFailure { AskFailure(kind: kind, agent: agent) }

    /// The next question would come to the same end, until the player has done something about it.
    var isLasting: Bool {
        switch kind {
        case .missing, .signedOut, .usedUp, .outdated, .gone: return true
        case .offline, .busy, .late, .malformed, .unclear: return false
        }
    }
    var text: String {
        switch kind {
        case .missing: return agent == .codex ? "没有找到 ChatGPT 应用，或者版本太旧。请安装最新版的 ChatGPT 并登录，再试一次。"
            : "没有找到 Claude Code，或者版本太旧。请安装最新版并登录，再试一次。"
        case .signedOut: return agent == .codex ? "ChatGPT 还没有登录，或者登录已经过期。请打开 ChatGPT 登录，再试一次。"
            : "Claude Code 还没有登录，或者登录已经过期。请在「终端」里运行 claude auth login 登录，再试一次。"
        case .usedUp(let time): return "你的 \(agent.allowance)用完了，等额度恢复后再试。" + (time.map { "恢复时间：\($0)。" } ?? "")
        case .offline: return "连不上 \(agent.company)，请检查网络，再试一次。"
        case .busy: return "\(agent.company) 那边现在太忙，过几分钟再试。"
        case .late: return "等了太久还没有结果，已经停下。可以再试一次。"
        case .outdated: return "\(agent.app) 的版本和炉边记牌对不上。请先把它更新到最新版，还不行就要等炉边记牌更新。"
        case .gone: return "选的模型现在不能用。请换一个模型，再试一次。"
        case .malformed: return "AI 回答的格式不对，可以再试一次。"
        case .unclear: return "这次没有得到能用的回答，可以再试一次。"
        }
    }
}

/// One way to ask, e.g. `Codex.ask`. It gives back what stops it, after which `done` is no
/// longer called. Main thread only.
typealias Asker = (_ question: Question, _ done: @escaping (Result<Data, AskFailure>) -> Void) -> () -> Void

/// One question on its way through somebody's program, from the start of the program to its end. Main thread only.
class Errand {
    final let agent: Agent, question: Question
    final private var done: ((Result<Data, AskFailure>) -> Void)?
    final private var process: Process?
    final private var folder: URL?
    final private var timers: [DispatchWorkItem] = []
    private static var open: [Errand] = [] // those with a process, or about to have one

    init(_ agent: Agent, _ question: Question, _ done: @escaping (Result<Data, AskFailure>) -> Void) {
        (self.agent, self.question, self.done) = (agent, question, done)
    }
    /// Begins, and gives back what stops it.
    final func launch(_ program: URL?) -> () -> Void {
        Self.open.append(self)
        if let program {
            after(question.limit) { $0.finish(.failure(.late)) }
            start(program)
        } else { DispatchQueue.main.async { self.finish(.failure(.missing)) } }
        return { self.stop() }
    }
    /// Before the app quits. The programs end within two seconds of being told, when nobody is
    /// left to clear up after them.
    static func stopAll() {
        for call in open {
            call.stop()
            call.clear()
        }
    }

    // What each program does in its own way
    func start(_ program: URL) {}
    func hear(_ line: Data) {}
    /// The environment, without keys, which would be charged instead of the allowance.
    var surroundings: [String: String] { ProcessInfo.processInfo.environment }

    final var isDone: Bool { done == nil }
    static func checked(_ answer: Data) -> Result<Data, AskFailure> {
        (try? JSONSerialization.jsonObject(with: answer)) == nil ? .failure(.malformed) : .success(answer)
    }
    /// An empty folder to work in, called desk, with the given files next to it.
    final func prepare(_ files: [(String, String)]) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ask-" + UUID().uuidString)
        self.folder = folder
        do {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("desk"), withIntermediateDirectories: true)
            for (name, text) in files { try Data(text.utf8).write(to: folder.appendingPathComponent(name)) }
            return folder
        } catch { finish(.failure(.unclear)); return nil }
    }
    final func run(_ program: URL, _ arguments: [String], input: URL? = nil, in folder: URL? = nil, ended: @escaping (Int32) -> Void) {
        let process = Process(), output = Pipe()
        process.executableURL = program
        process.arguments = arguments
        process.environment = surroundings
        process.currentDirectoryURL = folder ?? FileManager.default.temporaryDirectory
        process.standardInput = input.flatMap { try? FileHandle(forReadingFrom: $0) } ?? FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice // it names folders of the player
        do { try process.run() } catch { DispatchQueue.main.async { self.finish(.failure(.missing)) }; return }
        self.process = process
        Thread.detachNewThread {
            var rest = Data()
            while case let part = output.fileHandleForReading.availableData, !part.isEmpty {
                rest += part
                while let end = rest.firstIndex(of: 10) {
                    let line = Data(rest[..<end])
                    rest = Data(rest[(end+1)...])
                    DispatchQueue.main.async { self.hear(line) }
                }
            }
            process.waitUntilExit()
            DispatchQueue.main.async {
                if !rest.isEmpty { self.hear(rest) }
                self.process = nil
                if self.done == nil { self.close() } else { ended(process.terminationStatus) }
            }
        }
    }
    final func finish(_ result: Result<Data, AskFailure>) {
        guard let done else { return }
        stop()
        done(result.mapError { $0.by(agent) })
    }
    /// Lets it end by itself. It stays among the open ones until then.
    final func deliver(_ result: Result<Data, AskFailure>, grace: Double) {
        guard let done else { return }
        settle()
        after(grace) { $0.stop() }
        done(result.mapError { $0.by(agent) })
    }
    private func settle() {
        done = nil
        timers.forEach { $0.cancel() }
        timers = []
    }
    private func stop() {
        settle()
        guard let process, process.isRunning else { close(); return }
        process.terminate()
        // The number can belong to another program later, so ask the process itself.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
    }
    /// Nothing runs any more.
    private func close() {
        clear()
        Self.open.removeAll { $0 === self }
    }
    private func clear() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
    }
    @discardableResult final func after(_ seconds: Double, _ action: @escaping (Errand) -> Void) -> DispatchWorkItem {
        let item = DispatchWorkItem { [weak self] in self.map(action) }
        timers.append(item)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
        return item
    }
}

/// Asks the Codex that comes with the ChatGPT app. It uses the player's own login and allowance.
/// This never looks at the login itself, only at whether Codex says that there is one.
final class Codex: Errand {
    /// Where things are. Checks put something else there.
    struct Place {
        var program: URL?
        var home: URL // of Codex, with the login and the player's own instructions for it
        var patience = 12.0 // seconds without a network
        var grace = 6.0 // seconds to end by itself after the answer
        var extra: [String] = [] // settings
    }
    static var place: Place {
        let user = FileManager.default.homeDirectoryForCurrentUser
        let inside = "Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"
        let program = [URL(fileURLWithPath: "/" + inside), user.appendingPathComponent(inside)]
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
        return Place(program: program, home: user.appendingPathComponent(".codex"))
    }

    static func ask(_ question: Question, done: @escaping (Result<Data, AskFailure>) -> Void) -> () -> Void {
        ask(question, at: place, done: done)
    }
    static func ask(_ question: Question, at place: Place, done: @escaping (Result<Data, AskFailure>) -> Void) -> () -> Void {
        Codex(question, place, done).launch(place.program)
    }

    private let place: Place
    private var complaint = "" // the last thing that Codex reported
    private var answer: String? // the last thing that the AI said
    private var lost: DispatchWorkItem? // runs while there is no network

    private init(_ question: Question, _ place: Place, _ done: @escaping (Result<Data, AskFailure>) -> Void) {
        self.place = place
        super.init(.codex, question, done)
    }

    override func start(_ program: URL) {
        run(program, ["login", "status"]) { status in
            guard status == 0 else { self.finish(.failure(.signedOut)); return }
            self.send(with: program)
        }
    }
    override var surroundings: [String: String] { super.surroundings.filter { !["OPENAI_API_KEY", "CODEX_API_KEY"].contains($0.key) } }
    private func send(with program: URL) {
        // Codex reads its question and writes its answer here. It works in an empty folder.
        guard let folder = prepare([("role.md", question.role), ("shape.json", question.shape), ("question.txt", question.text)]) else { return }
        let answer = folder.appendingPathComponent("answer.json")
        run(URL(fileURLWithPath: "/usr/bin/sandbox-exec"),
            Self.fence(place.home) + [program.path] + Self.arguments(question, in: folder, extra: place.extra),
            input: folder.appendingPathComponent("question.txt")) { status in
            // Usually it has been heard by now.
            if status == 0, let data = try? Data(contentsOf: answer), !data.isEmpty { self.finish(Self.checked(data)) }
            else { self.finish(.failure(Self.failure(status, self.complaint))) }
        }
    }

    // MARK: What Codex is told

    /// Codex puts the player's own AGENTS.md in front of every question, and has no switch for
    /// that. Their notes are none of our business and would colour the answer, so it can't read them.
    static func fence(_ home: URL) -> [String] {
        // Either file can be a link. Both ends are blocked, by the names that the system uses.
        func real(_ path: String) -> String {
            guard let found = realpath(path, nil) else { return path }
            defer { free(found) }
            return String(cString: found)
        }
        let files = ["AGENTS.md", "AGENTS.override.md"].map { real(home.path) + "/" + $0 }
        let paths = Set(files + files.map(real)).sorted()
        let rules = paths.indices.map { "(literal (param \"F\($0)\"))" }.joined(separator: " ")
        return paths.enumerated().flatMap { ["-D", "F\($0.offset)=\($0.element)"] } + ["-p", "(version 1)(allow default)(deny file-read* \(rules))"]
    }
    /// Tried with Codex 0.180. Unknown names after -c are ignored, so those survive an update of ChatGPT.
    static func arguments(_ question: Question, in folder: URL, extra: [String] = []) -> [String] {
        func path(_ name: String) -> String { folder.appendingPathComponent(name).path }
        // Without these, a list of the player's skills and folders would be sent along.
        let silent = ["skills.include_instructions", "include_permissions_instructions", "include_apps_instructions",
                      "include_environment_context", "include_collaboration_mode_instructions"]
        // It has nothing to look up or to run. Every tool costs some of the allowance.
        let tools = ["shell_tool", "unified_exec", "image_generation", "apps", "plugins", "goals", "view_image", "sleep_tool", "browser_use",
                     "computer_use", "in_app_browser", "tool_suggest", "hooks", "collaboration_modes", "multi_agent", "shell_snapshot",
                     "model_catalog_in_context", "remote_plugin", "code_mode_host", "workspace_dependencies"]
        let settings = silent.map { $0 + "=false" } + tools.map { "features.\($0)=false" } +
            ["features.respect_system_proxy=true", "model_instructions_file=\"\(path("role.md"))\""] + extra
        return ["exec", "--ignore-user-config", "--ignore-rules", "--ephemeral", "--skip-git-repo-check", "-s", "read-only",
                "--web-search", "disabled", "--no-subagents", "--no-read-memories", "-m", question.model, "--effort", question.effort] +
            (question.isUrgent ? ["--service-tier", "fast"] : []) + [
                "-C", path("desk"), "--output-schema", path("shape.json"), "-o", path("answer.json"), "--json"] +
            settings.flatMap { ["-c", $0] } + ["-"]
    }

    // MARK: What Codex says

    /// It reports its progress in lines of JSON.
    override func hear(_ line: Data) {
        struct Event: Decodable {
            struct Reason: Decodable { let message: String? }
            struct Item: Decodable { let type: String?, text: String? }
            let type: String, message: String?, error: Reason?, item: Item?
        }
        guard !isDone, let event = try? JSONDecoder().decode(Event.self, from: line) else { return }
        let message = event.message ?? event.error?.message
        // It would wait for a network forever.
        if event.type == "error", message?.contains("waiting for network") == true {
            if lost == nil { lost = after(place.patience) { $0.finish(.failure(.offline)) } }
            return
        }
        lost?.cancel()
        lost = nil
        if event.type == "item.completed", event.item?.type == "agent_message", let text = event.item?.text { answer = text }
        // It ends about three seconds later, after sending some statistics of its own. Nobody has to wait for that.
        if event.type == "turn.completed", let answer { deliver(Self.checked(Data(answer.utf8)), grace: place.grace); return }
        guard event.type == "error" || event.type == "turn.failed", let message else { return }
        complaint = message
        // Trying again five times doesn't help somebody who has to sign in.
        if message.contains("401 Unauthorized") { finish(.failure(.signedOut)) }
    }
    static func failure(_ status: Int32, _ complaint: String) -> AskFailure {
        func says(_ words: String...) -> Bool {
            words.contains { word in
                // The number of a request can contain 401 as well.
                if word.allSatisfy(\.isNumber) { return complaint.range(of: "\\b\(word)\\b", options: .regularExpression) != nil }
                return complaint.localizedCaseInsensitiveContains(word)
            }
        }
        if says("usage limit", "quota") {
            let time = complaint.range(of: "try again at ").map { complaint[$0.upperBound...] }
            return .usedUp(until: time.map { String($0.hasSuffix(".") ? $0.dropLast() : $0) })
        }
        if says("401", "sign in", "log in", "not logged in") { return .signedOut }
        if says("model is not supported", "model_not_found", "requires a newer version") { return .gone }
        if status == 2 { return .outdated }
        if says("503", "502", "429", "overloaded", "at capacity") { return .busy }
        if says("error sending request", "stream disconnected", "connection failed") { return .offline }
        return .unclear
    }
}
