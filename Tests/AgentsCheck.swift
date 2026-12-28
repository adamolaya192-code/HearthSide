import Foundation
import Network

/// swiftc -swift-version 5 -O Sources/{Codex,Claude,Agents}.swift Tests/AgentsCheck.swift -o /tmp/AgentsCheck
/// Finding the AIs on a Mac, choosing one, and asking Claude Code. Everything is a stand-in, apart from the last part:
/// that starts the installed Claude Code with a server in here and a made-up key. No AI is ever asked.
@main
enum AgentsCheck {
    static func verify(_ ok: Bool, _ detail: String) {
        print(ok ? "OK" : "Failed:", detail)
        if !ok { Errand.stopAll(); wait(5); try? FileManager.default.removeItem(at: base); exit(1) }
    }
    static func wait(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end { RunLoop.main.run(until: .now.addingTimeInterval(0.02)) }
    }
    static let base = FileManager.default.temporaryDirectory.appendingPathComponent("agents check 检查 " + UUID().uuidString).resolvingSymlinksInPath()
    static func leftovers() -> Set<String> { Set(((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []).filter { $0.hasPrefix("ask-") }) }
    /// A program that writes down what it is told, and then does as `behaviour` says.
    static func program(_ name: String, _ behaviour: String) -> URL {
        let folder = base.appendingPathComponent(name), program = folder.appendingPathComponent("program")
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try! Data("#!/bin/sh\nhere=\"$(dirname \"$0\")\"\necho \"$@\" >> \"$here/calls\"\n\(behaviour)\n".utf8).write(to: program)
        try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        return program
    }
    static func text(_ name: String, _ file: String) -> String { (try? String(contentsOf: base.appendingPathComponent(name).appendingPathComponent(file), encoding: .utf8)) ?? "" }

    static func main() {
        setbuf(stdout, nil)
        try! FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        choices()
        claude()
        real()
        print("Agents passed")
    }

    // MARK: Finding and choosing

    static let list = """
    {"models":[{"slug":"gpt-7-sol","display_name":"GPT-7-Sol","visibility":"list","priority":3,"additional_speed_tiers":["fast"]},
    {"slug":"gpt-7-astra","display_name":"GPT-7-Astra","visibility":"list","priority":1,"additional_speed_tiers":["fast"]},
    {"slug":"gpt-7-secret","display_name":"Secret","visibility":"hide","priority":0},
    {"slug":"gpt-6.3-astra","display_name":"GPT-6.3-Astra","visibility":"list","priority":4,"additional_speed_tiers":["fast"]},
    {"slug":"gpt-7-nova","visibility":"list","priority":2},
    {"slug":"gpt-6-luna","display_name":"GPT-6-Luna","visibility":"list","priority":9,"additional_speed_tiers":[]}]}
    """
    /// Settings that are gone when the check is over, and never reach the disk.
    final class Memory: UserDefaults {
        private var kept: [String: Any] = [:]
        init() { super.init(suiteName: nil)! }
        override func object(forKey name: String) -> Any? { kept[name] }
        override func string(forKey name: String) -> String? { kept[name] as? String }
        override func data(forKey name: String) -> Data? { kept[name] as? Data }
        override func dictionary(forKey name: String) -> [String: Any]? { kept[name] as? [String: Any] }
        override func set(_ value: Any?, forKey name: String) { kept[name] = value }
    }
    static func choices() {
        let store = Memory()
        try! FileManager.default.createDirectory(at: base.appendingPathComponent("Apps/Cursor.app"), withIntermediateDirectories: true)
        try! Data(list.utf8).write(to: base.appendingPathComponent("list.json"))
        let codex = program("codex", "case \"$1\" in login) exit 0;; debug) cat \"$here/../list.json\";; *) exit 9;; esac")
        let claude = program("claude", "[ -e \"$here/signed\" ]")
        var asked: [(Agent, Question)] = [], reply: ((Result<Data, AskFailure>) -> Void)?, changes = 0
        func desk(codex: URL?, claude: URL?) -> AgentDesk {
            let desk = AgentDesk(store: store, places: .init(codex: { codex }, claude: { claude }, apps: [base.appendingPathComponent("Apps").path]),
                                 askers: [.codex: { asked.append((.codex, $0)); reply = $1; return {} }, .claude: { asked.append((.claude, $0)); reply = $1; return {} }])
            desk.changed = { if $0 == .advice { changes += 1 } }
            return desk
        }
        func look(_ desk: AgentDesk) { desk.look(); verify(desk.isLooking, "it looks around in the background"); wait(20) { !desk.isLooking } }
        let first = desk(codex: codex, claude: claude)
        verify(first.states.isEmpty && first.agent == .codex && first.label(for: .advice) == "ChatGPT · GPT-6.3-Astra" && first.model(for: .counter) == .usual, "before the first look, it is what it always was")
        look(first)
        verify(first.states == [.codex: .ready, .claude: .signedOut] && first.others == ["Cursor"], "it finds who is signed in, and what can't be asked: \(first.states) \(first.others)")
        verify(text("codex", "calls").split(separator: "\n").sorted() == ["debug models", "login status"] && text("claude", "calls") == "--setting-sources= auth status\n", "only asks for the login and the models, never a question")
        verify(first.models[.codex]?.map(\.id) == ["gpt-7-astra", "gpt-7-nova", "gpt-7-sol", "gpt-6.3-astra", "gpt-6-luna"], "the models in Codex's own order, without hidden ones")
        verify(first.models[.codex]?[1].name == "GPT-7-Nova" && first.models[.codex]?[1].note == nil, "one that came out later gets a name but no praise")
        verify(first.model(for: .advice).id == "gpt-6.3-astra", "a newer model doesn't replace the chosen one by itself")
        let shown = first.shown(for: .advice)
        verify(shown.few.map(\.id) == ["gpt-7-astra", "gpt-7-sol", "gpt-6.3-astra", "gpt-6-luna"] && shown.rest.map(\.id) == ["gpt-7-nova"], "the newest of each kind and the one in use come first")

        let known = first.models[.codex]!
        verify(first.note(known[0], for: .advice) == "能力最强" && first.note(known[1], for: .advice) == nil && first.note(known[3], for: .counter) == "较早的版本"
               && first.note(known[3], for: .advice)?.contains("实测") == true && first.note(known[4], for: .counter)?.contains("实测") == true, "what is said about each")

        first.choose(.claude)
        verify(first.agent == .codex && changes == 0, "nobody is signed in there, so it can't be chosen")
        first.choose(first.models[.codex]![4], for: .advice)
        verify(first.model(for: .advice).id == "gpt-6-luna" && first.model(for: .counter).id == "gpt-6.3-astra" && changes == 1, "each use has a model of its own")
        first.choose(first.models[.codex]![4], for: .advice)
        verify(changes == 1, "the same one again changes nothing")

        let question = Question(role: "r", text: "t", shape: "{}", limit: 60, effort: "medium", isUrgent: true)
        // Before anybody opens the choice again.
        first.choose(known[2], for: .counter)
        verify(changes == 1, "a model for the other use has nothing to do with this one")
        let restarted = desk(codex: codex, claude: claude)
        _ = restarted.asker(.counter)(question) { _ in }
        verify(asked.last!.1.model == "gpt-7-sol" && asked.last!.1.isUrgent && restarted.models[.codex] == known && restarted.states.isEmpty, "after a restart, the chosen model is still told to hurry")
        first.choose(known[3], for: .counter)
        verify(first.wait(for: .counter) == 60, "how long it takes with the chosen model")
        let waiting = desk(codex: codex, claude: claude)
        _ = waiting.asker(.counter)(question) { _ in }
        waiting.choose(known[4], for: .counter)
        verify(waiting.wait(for: .counter) == 60 && waiting.time(waiting.model(for: .counter), for: .counter)?.seconds == 48, "and with the one that is already on it")
        waiting.choose(known[1], for: .counter)
        _ = waiting.asker(.counter)(question) { _ in }
        waiting.choose(known[3], for: .counter)
        verify(waiting.wait(for: .counter) == nil, "or not at all, if nobody knows")
        first.choose(known[4], for: .counter)
        first.choose(known[3], for: .counter)
        asked = []
        verify(first.time(known[1], for: .advice) == nil && first.time(first.model(for: .advice), for: .advice)?.isOwn == false && first.time(.usual, for: .advice).map { $0.seconds == 12 && !$0.isOwn } == true, "no time for one that nobody has tried")
        var results: [Result<Data, AskFailure>] = []
        for (i, delay) in [0.1, 0.5, 0.3].enumerated() {
            _ = first.asker(.advice)(question) { results.append($0) }
            verify(asked.count == i+1 && asked[i].0 == .codex && asked[i].1.model == "gpt-6-luna" && !asked[i].1.isUrgent && asked[i].1.effort == "medium" && asked[i].1.text == "t", "the chosen model gets the question, and isn't told to hurry when it can't")
            wait(delay)
            reply?(.success(Data()))
        }
        _ = first.asker(.advice)(question) { results.append($0) }
        reply?(.failure(.busy))
        let time = first.time(first.model(for: .advice), for: .advice)
        verify(results.count == 4 && results.last == .failure(.busy) && time.map { $0.isOwn && abs($0.seconds-0.3) < 0.12 } == true, "the time in the middle, without the one that failed: \(String(describing: time))")
        verify(first.time(first.model(for: .advice), for: .counter)?.isOwn == false, "and only for the use that it was measured for")
        _ = first.asker(.counter)(question) { _ in }
        verify(asked.last!.1.model == "gpt-6.3-astra" && asked.last!.1.isUrgent, "the other use still asks its own model")

        try! Data().write(to: base.appendingPathComponent("claude/signed"))
        look(first)
        first.choose(.claude)
        verify(first.agent == .claude && changes == 2 && first.label(for: .advice) == "Claude Code · Claude Opus", "after signing in and looking again, it can be chosen")
        first.choose(AIModel.claude[1], for: .advice)
        _ = first.asker(.advice)(question) { _ in }
        verify(asked.last!.0 == .claude && asked.last!.1.model == "sonnet" && !asked.last!.1.isUrgent, "then Claude Code gets the questions")
        verify(first.shown(for: .advice).few == AIModel.claude && first.shown(for: .advice).rest.isEmpty, "with its own models")

        let second = desk(codex: codex, claude: claude)
        verify(second.agent == .claude && second.model(for: .advice).id == "sonnet" && second.model(for: .counter).id == "opus", "all of it is still there after a restart")
        look(second)
        second.choose(.codex)
        verify(second.model(for: .advice).id == "gpt-6-luna" && second.time(second.model(for: .advice), for: .advice)?.isOwn == true, "each AI keeps its models and times")
        try! Data(list.replacingOccurrences(of: "gpt-6-luna", with: "gpt-8-luna").utf8).write(to: base.appendingPathComponent("list.json"))
        look(second)
        let gone = second.model(for: .advice)
        verify(gone.id == "gpt-6-luna" && gone.name == "GPT-6-Luna" && second.isGone(gone) && second.note(gone, for: .advice) == "已经不能用了，请换一个" && !second.isGone(second.model(for: .counter)) && second.shown(for: .advice).few.last == gone,
               "a chosen model that is no longer there stays chosen, and says so")

        let none = desk(codex: nil, claude: nil)
        look(none)
        verify(none.states == [.codex: .missing, .claude: .missing] && !none.models[.codex]!.isEmpty, "a Mac without any of them")
        let silent = desk(codex: program("silent", "case \"$1\" in login) exit 0;; *) exit 1;; esac"), claude: nil)
        look(silent)
        verify(silent.states[.codex] == .ready && silent.models[.codex] == second.models[.codex], "a Codex that doesn't list its models keeps the ones from last time")
        let empty = AgentDesk(store: Memory(), places: .init(codex: { program("silent2", "[ \"$1\" = login ]") }, claude: { nil }, apps: []), askers: [:])
        look(empty)
        verify(empty.models[.codex] == [.usual], "or at least the usual one")
        let begun = Date(), stuck = desk(codex: program("loose", "sleep 25 & exit 0"), claude: program("deaf", "echo $$ > \"$here/pid\"; trap '' TERM; while :; do sleep 1; done"))
        look(stuck)
        let deaf = pid_t(text("deaf", "pid").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let seconds = -begun.timeIntervalSinceNow, isThere = kill(deaf, 0) == 0
        verify(stuck.states == [.codex: .ready, .claude: .unknown] && seconds < 15, "one that never answers doesn't stop the others: \(seconds) s, \(stuck.states)")
        wait(3) { kill(deaf, 0) != 0 } // the system takes a moment
        verify(deaf > 0 && kill(deaf, 0) != 0, "and is ended\(isThere ? ", a moment later" : "")")
    }

    // MARK: Claude Code

    static let question = Question(role: "你是测试。", text: String(repeating: "一二三四五六七八九十", count: 9000) + "\n“结尾”",
                                   shape: #"{"type":"object","additionalProperties":false,"required":["ok"],"properties":{"ok":{"type":"boolean"}}}"#, limit: 20, effort: "medium", model: "opus")
    final class Trial {
        let name: String
        var result: Result<Data, AskFailure>?, seconds = 0.0, answers = 0, stop: () -> Void = {}
        init(_ name: String, _ behaviour: String, login: String = "exit 0", limit: Double = 20) {
            self.name = name
            let program = AgentsCheck.program(name, "if [ \"$2\" = auth ]; then \(login); fi\necho $$ > \"$here/pid\"; for a in \"$@\"; do echo \"$a\"; done > \"$here/arguments\"; env > \"$here/env\"; ls -a > \"$here/files\"; cat > \"$here/question\"\n\(behaviour)")
            var question = AgentsCheck.question, begin = Date()
            question.limit = limit
            begin = .now
            stop = Claude.ask(question, at: .init(program: program, grace: 2)) { [unowned self] result in
                (self.result, seconds) = (result, -begin.timeIntervalSinceNow)
                answers += 1
            }
        }
        func text(_ file: String) -> String { AgentsCheck.text(name, file) }
        var isAlive: Bool { pid_t(text("pid").trimmingCharacters(in: .whitespacesAndNewlines)).map { kill($0, 0) == 0 } ?? false }
        var failure: AskFailure? { if case .failure(let failure)? = result { return failure }; return nil }
    }
    static func fails(_ status: String, _ words: String) -> String {
        "echo '{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":true,\"api_error_status\":\(status),\"result\":\"\(words)\"}'; exit 1"
    }
    static func claude() {
        let before = leftovers()
        setenv("ANTHROPIC_API_KEY", "a key that would be charged", 1)
        setenv("ANTHROPIC_BASE_URL", "http://127.0.0.1:1", 1)
        setenv("CLAUDECODE", "1", 1)
        let answer = "{\"type\":\"result\",\"is_error\":false,\"result\":\"好了\",\"structured_output\":{\"ok\":true}}"
        let good = Trial("good", "echo '{\"type\":\"system\"}'; echo '\(answer)'; exit 0")
        let slowly = Trial("slowly", "echo '\(answer)'; exec sleep 30")
        let plain = Trial("plain", "printf '%s' '{\"type\":\"result\",\"is_error\":false,\"result\":\"{\\\"ok\\\":false}\"}'")
        let chat = Trial("chat", "echo '{\"type\":\"result\",\"is_error\":false,\"result\":\"抱歉\"}'")
        let out = Trial("out", "exit 0", login: "exit 1")
        let trials: [(Trial, AskFailure)] = [
            (chat, .malformed), (out, .signedOut), (Trial("expired", fails("401", "Failed to authenticate. API Error: 401 test")), .signedOut),
            (Trial("model", fails("404", "There is an issue with the selected model (x). It may not exist.")), .gone),
            (Trial("busy", fails("429", "API Error: Request rejected (429)")), .busy),
            (Trial("limited", fails("429", "API Error: Server is temporarily limiting requests (not your usage limit) · Rate limited")), .busy), (Trial("full", fails("null", "API Error: Repeated 529 Overloaded errors. The API is at capacity")), .busy),
            (Trial("offline", fails("null", "API Error: Unable to connect to API (ConnectionRefused)")), .offline),
            (Trial("used", fails("429", "You\u{2019}ve hit your session limit · resets 3:40pm (Asia/Shanghai)")), .usedUp(until: "3:40pm")),
            (Trial("flag", "echo 'error: unknown option' >&2; exit 1"), .outdated), (Trial("silent", "exit 0"), .unclear), (Trial("late", "exec sleep 30", limit: 2), .late)]
        var missing: AskFailure?
        _ = Claude.ask(question, at: .init(program: nil)) { if case .failure(let failure) = $0 { missing = failure } }
        let stopped = Trial("stopped", "exec sleep 30")
        wait(5) { !stopped.text("pid").isEmpty }
        wait(0.3)
        stopped.stop()
        wait(25) { good.result != nil && slowly.result != nil && plain.result != nil && trials.allSatisfy { $0.0.result != nil } }
        func object(_ trial: Trial) -> [String: Bool]? { (try? trial.result?.get()).flatMap { try? JSONDecoder().decode([String: Bool].self, from: $0) } }
        verify(object(good) == ["ok": true] && object(plain) == ["ok": false], "the answer in the asked form, or else its words, \(good.seconds) s")
        verify(object(slowly) == ["ok": true] && slowly.seconds < 10, "without waiting for it to end")
        // As they are written in Claude Code 2.1.204.
        for (words, time) in [("You've hit your weekly limit · resets Jan 3, 9am", "Jan 3, 9am"), ("You've hit your Opus limit · resets 9pm", "9pm"), ("You've hit your monthly spend limit. /model to switch models.", nil),
                              ("You're out of extra usage · resets 5am", "5am"), ("You're out of usage credits. /model to switch models.", nil), ("Your org is out of usage · contact your admin", nil), ("Credit balance is too low", nil)] as [(String, String?)] {
            verify(Claude.failure(429, words) == .usedUp(until: time) && Claude.failure(nil, words) == .usedUp(until: time), "used up: \(words)")
        }
        for (trial, failure) in trials { verify(trial.failure == failure.by(.claude) && trial.answers == 1, "\(trial.name): \(trial.failure.map(\.text) ?? "no failure")") }
        verify(missing == AskFailure.missing.by(.claude) && missing!.text.contains("Claude Code") && missing!.isLasting && AskFailure.gone.isLasting, "not installed: \(missing!.text)")
        verify(!trials.contains { $0.1 != .gone && $0.0.failure!.text.contains("ChatGPT") || $0.0.failure!.text.contains("OpenAI") }, "nothing speaks of the other AI")
        verify(good.text("question") == question.text, "it reads the whole question")
        verify(good.text("arguments") == Claude.arguments(question).joined(separator: "\n")+"\n" && good.text("arguments").contains("--safe-mode\n--model\nopus\n--effort\nmedium\n--tools\n\n--system-prompt\n你是测试。\n"),
               "told which model, how long to think, and to use no tools")
        verify(good.text("files") == ".\n..\n", "in an empty folder")
        let env = good.text("env").split(separator: "\n")
        verify(!env.contains { $0.hasPrefix("ANTHROPIC_") || $0.hasPrefix("CLAUDECODE") } && env.contains("CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1"), "without a key that would be charged or another server")
        for name in ["ANTHROPIC_API_KEY", "ANTHROPIC_BASE_URL", "CLAUDECODE"] { unsetenv(name) }
        wait(8) { !stopped.isAlive && !slowly.isAlive && leftovers().subtracting(before).isEmpty }
        verify(stopped.answers == 0 && !stopped.isAlive && !slowly.isAlive && leftovers().subtracting(before).isEmpty, "a stopped one ends without an answer, and no files are left")
    }

    /// What the installed Claude Code really sends. An update can change that.
    static func real() {
        guard let program = Claude.place.program else { print("Claude Code isn't installed, the real one is not checked"); return }
        let server = Server(), before = leftovers(), home = base.appendingPathComponent("claude home")
        try! FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try! Data("私人说明，不能发出去".utf8).write(to: home.appendingPathComponent("CLAUDE.md"))
        try! Data(#"{"env":{"ANTHROPIC_BASE_URL":"http://127.0.0.1:1","ANTHROPIC_AUTH_TOKEN":"made-up"}}"#.utf8).write(to: home.appendingPathComponent("settings.json"))
        wait(3) { server.port != nil }
        var result: Result<Data, AskFailure>?
        let place = Claude.Place(program: program, extra: ["ANTHROPIC_BASE_URL": "http://127.0.0.1:\(server.port ?? 0)", "ANTHROPIC_API_KEY": "made-up-for-a-server-on-this-mac", "CLAUDE_CONFIG_DIR": home.path])
        _ = Claude.ask(question, at: place) { result = $0 }
        wait(25) { result != nil }
        guard case .success(let data)? = result else { verify(false, "the real Claude Code: \(String(describing: result)), requests \(server.requests.count)"); return }
        verify((try? JSONDecoder().decode([String: Bool].self, from: data)) == ["ok": true], "the real Claude Code gives back the answer, and doesn't go to the server in its settings")
        let sent = server.requests.first { $0.contains("一二三四五六七八九十") } ?? ""
        verify(sent.contains(question.role) && sent.contains("\"effort\":\"medium\""), "it sends the question and the role, \(sent.count) characters with \(question.text.count) of ours")
        let traces = [NSHomeDirectory(), NSUserName() + "/", "/Users/", "私人说明", "CLAUDE.md", "SKILL.md", base.path, FileManager.default.temporaryDirectory.path]
        verify(!traces.contains { sent.contains($0) || sent.contains($0.replacingOccurrences(of: "/", with: "\\/")) }, "without folders, skills or the player's own notes")
        verify(sent.count < question.text.count + 12_000, "and without its long instructions")
        wait(8) { leftovers().subtracting(before).isEmpty }
        verify(leftovers().subtracting(before).isEmpty, "its files are gone")
    }

    /// Takes a question in place of Anthropic.
    final class Server {
        private let listener = try! NWListener(using: .tcp, on: .any)
        private(set) var requests: [String] = []
        var port: UInt16? { listener.state == .ready ? listener.port?.rawValue : nil }
        init() {
            listener.newConnectionHandler = { [unowned self] connection in
                connection.start(queue: .main)
                read(connection, Data())
            }
            listener.start(queue: .main)
        }
        private func read(_ connection: NWConnection, _ before: Data) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] part, _, ended, error in
                guard let self else { return }
                let data = before + (part ?? Data())
                if let gap = data.range(of: Data("\r\n\r\n".utf8)) {
                    let head = String(decoding: data[..<gap.lowerBound], as: UTF8.self)
                    let length = head.lowercased().split(separator: "\r\n").first { $0.hasPrefix("content-length:") }.flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) } ?? 0
                    if data.count - gap.upperBound >= length {
                        self.answer(connection, head, String(decoding: data[gap.upperBound...], as: UTF8.self))
                        return
                    }
                }
                if ended || error != nil { connection.cancel() } else { self.read(connection, data) }
            }
        }
        private func answer(_ connection: NWConnection, _ head: String, _ body: String) {
            var reply = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            if head.hasPrefix("POST /v1/messages"), !head.contains("count_tokens") {
                requests.append(head + body)
                let isAnswered = body.contains("\"tool_result\"")
                let block: [String: Any] = isAnswered ? ["type": "text", "text": ""] : ["type": "tool_use", "id": "toolu_1", "name": "StructuredOutput", "input": [String: Any]()]
                let delta: [String: Any] = isAnswered ? ["type": "text_delta", "text": "好了"] : ["type": "input_json_delta", "partial_json": "{\"ok\":true}"]
                let start: [String: Any] = ["id": "msg_1", "type": "message", "role": "assistant", "model": "test", "content": [Any](), "usage": ["input_tokens": 1, "output_tokens": 1]]
                let events: [[String: Any]] = [["type": "message_start", "message": start], ["type": "content_block_start", "index": 0, "content_block": block],
                                               ["type": "content_block_delta", "index": 0, "delta": delta], ["type": "content_block_stop", "index": 0],
                                               ["type": "message_delta", "delta": ["stop_reason": isAnswered ? "end_turn" : "tool_use"], "usage": ["output_tokens": 2]], ["type": "message_stop"]]
                let text = events.map { "event: \($0["type"]!)\ndata: " + String(decoding: try! JSONSerialization.data(withJSONObject: $0), as: UTF8.self) + "\n\n" }.joined()
                reply = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nContent-Length: \(text.utf8.count)\r\nConnection: close\r\n\r\n" + text
            }
            connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
