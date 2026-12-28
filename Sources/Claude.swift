import Foundation

/// Asks the Claude Code that the player has installed and signed in to themselves, unchanged, with their own allowance.
/// This never looks at the login itself, only at whether Claude Code says that there is one.
final class Claude: Errand {
    /// Where things are. Checks put something else there.
    struct Place {
        var program: URL?
        var grace = 3.0 // seconds to end by itself after the answer
        var extra: [String: String] = [:] // added to the environment
    }
    static var place: Place {
        let user = FileManager.default.homeDirectoryForCurrentUser.path
        let program = [user + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude", user + "/.claude/local/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
        return Place(program: program.map { URL(fileURLWithPath: $0) })
    }

    static func ask(_ question: Question, done: @escaping (Result<Data, AskFailure>) -> Void) -> () -> Void {
        ask(question, at: place, done: done)
    }
    static func ask(_ question: Question, at place: Place, done: @escaping (Result<Data, AskFailure>) -> Void) -> () -> Void {
        Claude(question, place, done).launch(place.program)
    }

    private let place: Place
    private var outcome: Result<Data, AskFailure>?

    private init(_ question: Question, _ place: Place, _ done: @escaping (Result<Data, AskFailure>) -> Void) {
        self.place = place
        super.init(.claude, question, done)
    }

    override func start(_ program: URL) {
        run(program, Self.login) { status in
            guard status == 0 else { self.finish(.failure(.signedOut)); return }
            guard let folder = self.prepare([("question.txt", self.question.text)]) else { return }
            self.run(program, Self.arguments(self.question), input: folder.appendingPathComponent("question.txt"), in: folder.appendingPathComponent("desk")) { status in
                self.finish(self.outcome ?? .failure(status == 0 ? .unclear : .outdated))
            }
        }
    }
    /// Asks whether somebody is signed in. Without the player's settings files, which can name another server and a key for it:
    /// then the question would go to somebody else than the player was told. The sign-in itself is kept somewhere else.
    static let login = [noSettings, "auth", "status"]
    private static let noSettings = "--setting-sources="
    /// Nothing of the player's own: no keys, no other server, and nothing from a Claude that may have started this app.
    static var environment: [String: String] {
        ProcessInfo.processInfo.environment.filter { name, _ in !["ANTHROPIC_", "CLAUDE"].contains { name.hasPrefix($0) } || name == "CLAUDE_CONFIG_DIR" }
    }
    override var surroundings: [String: String] {
        Self.environment.merging(["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1", "CLAUDE_CODE_MAX_RETRIES": "2"].merging(place.extra) { $1 }) { $1 }
    }
    /// Tried with Claude Code 2.1.204 and a server on this Mac on 2026-12-28. Besides the question, it sends the date.
    /// Safe mode leaves out the player's own notes, skills, hooks and servers. It has no tools, so it can't look at anything.
    static func arguments(_ question: Question) -> [String] {
        ["-p", noSettings, "--safe-mode", "--model", question.model, "--effort", question.effort, "--tools", "", "--system-prompt", question.role,
         "--no-session-persistence", "--output-format", "json", "--json-schema", question.shape]
    }

    /// It says everything at once, in one line of JSON.
    override func hear(_ line: Data) {
        guard !isDone, let said = try? JSONSerialization.jsonObject(with: line) as? [String: Any], said["type"] as? String == "result" else { return }
        let words = said["result"] as? String ?? ""
        if said["is_error"] as? Bool != false {
            outcome = .failure(Self.failure(said["api_error_status"] as? Int, words))
        } else if let answer = said["structured_output"], let data = try? JSONSerialization.data(withJSONObject: answer) {
            outcome = .success(data)
        } else { outcome = Self.checked(Data(words.utf8)) }
        if case .success? = outcome { deliver(outcome!, grace: place.grace) }
    }
    static func failure(_ status: Int?, _ words: String) -> AskFailure {
        func says(_ some: String...) -> Bool { some.contains { words.localizedCaseInsensitiveContains($0) } }
        if says("not your usage limit") { return .busy } // "Server is temporarily limiting requests (not your usage limit)"
        // "You've hit your session limit · resets 3:45pm", also weekly or for one model, and "You're out of extra usage".
        let isUsedUp = words.range(of: "hit your .{0,40}limit|out of (extra )?usage", options: [.regularExpression, .caseInsensitive]) != nil
        if isUsedUp || says("usage limit", "limit reached", "credit balance") {
            let time = ["resets at ", "resets "].lazy.compactMap { words.range(of: $0) }.first.map { words[$0.upperBound...] }
            return .usedUp(until: time.map { String($0.prefix { !$0.isNewline && !"·(".contains($0) }).trimmingCharacters(in: CharacterSet(charactersIn: " .")) })
        }
        if status == 401 || status == 403 || says("/login", "not logged in", "authentication") { return .signedOut }
        if status == 404 || says("issue with the selected model", "model_not_found") { return .gone }
        if status.map({ $0 == 429 || $0 >= 500 }) == true || says("overloaded", "at capacity") { return .busy }
        if says("connection", "unable to connect", "timed out", "ECONN", "ENOTFOUND", "fetch failed") { return .offline }
        return .unclear
    }
}
