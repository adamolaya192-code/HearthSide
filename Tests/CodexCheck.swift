import Foundation
import Network

/// Asks a stand-in for Codex that fails in every known way, and then the real one, whose
/// questions go to a server in here. OpenAI is never asked, so this costs no allowance.
@main
enum CodexCheck {
    static func verify(_ ok: Bool, _ detail: String) {
        print(ok ? "OK" : "Failed:", detail)
        if !ok { Errand.stopAll(); wait(5); exit(1) } // one that ignores being told is killed after 4
    }
    static func wait(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end { RunLoop.main.run(until: .now.addingTimeInterval(0.02)) }
    }
    static func isAlive(_ pid: pid_t?) -> Bool { pid.map { kill($0, 0) == 0 } ?? false }
    static let base = FileManager.default.temporaryDirectory.appendingPathComponent("codex check 检查 " + UUID().uuidString).resolvingSymlinksInPath()
    static let question = Question(role: "你是测试。", text: String(repeating: "一二三四五六七八九十", count: 9000) + "\n“结尾”", shape: #"{"type":"object","additionalProperties":false,"required":["ok"],"properties":{"ok":{"type":"boolean"}}}"#, limit: 20)

    /// One question to a stand-in, which does what real Codex was seen doing.
    final class Trial {
        let folder: URL
        let begin = Date()
        var result: Result<Data, AskFailure>?, seconds = 0.0, answers = 0
        var stop: () -> Void = {}
        init(_ name: String, _ behaviour: String, login: String = "exit 0", limit: Double = 20, patience: Double = 12, grace: Double = 6) {
            folder = CodexCheck.base.appendingPathComponent(name)
            let home = folder.appendingPathComponent("home"), program = folder.appendingPathComponent("codex")
            try! FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try! Data("私人说明".utf8).write(to: folder.appendingPathComponent("真正的说明.md"))
            try! FileManager.default.createSymbolicLink(at: home.appendingPathComponent("AGENTS.md"), withDestinationURL: folder.appendingPathComponent("真正的说明.md"))
            try! Data("公开".utf8).write(to: home.appendingPathComponent("other.md"))
            try! Data(login.utf8).write(to: folder.appendingPathComponent("login"))
            try! Data(behaviour.utf8).write(to: folder.appendingPathComponent("behaviour"))
            // The system looks into every new program before it runs, so all of them share one.
            try! FileManager.default.createSymbolicLink(at: program, withDestinationURL: Trial.program)
            var question = CodexCheck.question
            question.limit = limit
            stop = Codex.ask(question, at: .init(program: program, home: home, patience: patience, grace: grace)) { [unowned self] result in
                self.result = result
                self.seconds = -begin.timeIntervalSinceNow
                self.answers += 1
            }
        }
        static let program: URL = {
            let program = CodexCheck.base.appendingPathComponent("stand-in")
            let script = """
            #!/bin/sh
            here="$(dirname "$0")"
            if [ "$1" = login ]; then . "$here/login"; fi
            echo $$ > "$here/pid"
            for a in "$@"; do echo "$a"; [ "$last" = -o ] && answer="$a"; last="$a"; done > "$here/arguments"
            cat > "$here/question"
            cat "$here/home/AGENTS.md" "$here/真正的说明.md" "$here/home/other.md" > "$here/notes" 2>/dev/null
            answer="$(grep -A1 '^-o$' "$here/arguments" | tail -1)"
            say() { echo "{\\"type\\":\\"$1\\",\\"message\\":\\"$2\\"}"; }
            answers() { echo "{\\"type\\":\\"item.completed\\",\\"item\\":{\\"type\\":\\"agent_message\\",\\"text\\":\\"$1\\"}}"; }
            completes() { echo '{"type":"turn.completed"}'; }
            echo '{"type":"thread.started","thread_id":"1"}'
            . "$here/behaviour"
            """
            try! Data(script.utf8).write(to: program)
            try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
            return program
        }()
        func text(_ name: String) -> String { (try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)) ?? "" }
        var pid: pid_t? { pid_t(text("pid").trimmingCharacters(in: .whitespacesAndNewlines)) }
        var failure: AskFailure? { if case .failure(let failure)? = result { return failure }; return nil }
    }

    static func leftovers() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? []).filter { $0.hasPrefix("ask-") } }

    static func main() {
        setbuf(stdout, nil)
        try! FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let before = Set(leftovers())
        // Gives up in the end, in case this check is cut off and nobody is left to stop it.
        let hang = "trap '' HUP; n=0; while [ $n -lt 300 ]; do sleep 0.1; n=$((n+1)); done"

        // All of these at the same time.
        let good = Trial("good", "sleep 0.3; echo '{\"type\":\"item.completed\",\"item\":{\"type\":\"error\",\"message\":\"Failed to read global AGENTS.md\"}}'; echo '{\"ok\":true}' > \"$answer\"; echo '{\"type\":\"turn.completed\"}'")
        // These have answered, but take their time to end.
        let yes = #"answers '{\\"ok\\":true}'"#
        let heard = Trial("heard", "answers '还在想'; \(yes); completes; echo '{\"ok\":false}' > \"$answer\"; " + hang, grace: 1.2)
        let deaf = Trial("deaf", "trap '' TERM; \(yes); completes; " + hang, grace: 0.1)
        let odd = Trial("odd", "\(yes); completes; sleep 0.3; say error 'unexpected status 503'; exit 1")
        let words = Trial("words", "answers '抱歉，不行'; completes; exit 0")
        let half = Trial("half", "\(yes); say error 'unexpected status 503 Service Unavailable'; exit 1") // the turn never ended
        let hiccup = Trial("hiccup", "say error 'Reconnecting... waiting for network (Connection failed)'; sleep 0.4; say error 'Reconnecting... 1/5'; sleep 1; echo '{\"ok\":true}' > \"$answer\"", patience: 0.9)
        let used = Trial("used", "say error 'You’ve hit your usage limit. Upgrade to Pro (https://chatgpt.com/explore/pro) or try again at 3:41 PM.'; exit 1")
        let expired = Trial("expired", "say error 'Reconnecting... 1/5 (unexpected status 401 Unauthorized: token expired)'; " + hang)
        let offline = Trial("offline", "for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do say error 'Reconnecting... waiting for network (Connection failed: error sending request)'; sleep 0.2; done", patience: 1)
        verify(Codex.failure(1, "unexpected status 503 Service Unavailable, request id: 9f401a-c401") == .busy, "a request number is no reason")
        let busy = Trial("busy", "say error 'unexpected status 503 Service Unavailable: overloaded'; echo '{\"type\":\"turn.failed\",\"error\":{\"message\":\"unexpected status 503 Service Unavailable\"}}'; exit 1")
        let model = Trial("model", "say error \"The 'x' model is not supported when using Codex with a ChatGPT account.\"; exit 1")
        let flag = Trial("flag", "exit 2")
        let empty = Trial("empty", "exit 0")
        let chat = Trial("chat", "echo '抱歉，{ok' > \"$answer\"")
        let crash = Trial("crash", "kill -9 $$")
        let slow = Trial("slow", hang, limit: 1.5)
        let out = Trial("out", "exit 0", login: "exit 1")
        let stopped = Trial("stopped", hang), stubborn = Trial("stubborn", "trap '' TERM; " + hang)
        var missing: AskFailure?
        _ = Codex.ask(question, at: .init(program: nil, home: base)) { if case .failure(let failure) = $0 { missing = failure } }
        verify(missing == nil, "asking never answers at once")
        wait(5) { heard.result != nil && deaf.result != nil }
        verify([heard, deaf].allSatisfy { if case .success(let data)? = $0.result { return data == Data("{\"ok\":true}".utf8) } else { return false } } && isAlive(heard.pid) && isAlive(deaf.pid),
               String(format: "%.1f s: the last thing that the AI said is the answer, before Codex ends", heard.seconds))
        let next = Trial("next", "\(yes); completes; exit 0")

        wait(5) { stopped.pid != nil && stubborn.pid != nil }
        wait(0.3)
        verify(isAlive(stopped.pid) && isAlive(stubborn.pid), "two questions are on their way")
        stopped.stop()
        stubborn.stop()
        wait(2) { !isAlive(stopped.pid) }
        verify(!isAlive(stopped.pid) && isAlive(stubborn.pid), "a question that is taken back ends its process, and no other")
        let rest = [good, heard, deaf, odd, words, half, next, hiccup, used, expired, offline, busy, model, flag, empty, chat, crash, slow, out]
        wait(8) { rest.allSatisfy { $0.result != nil } }

        if case .success(let data)? = good.result { verify(data == Data("{\"ok\":true}\n".utf8), "an answer") } else { verify(false, "no answer: \(String(describing: good.result))") }
        verify(good.text("question") == question.text, "\(question.text.utf8.count) bytes arrive as they are")
        verify(good.text("notes") == "公开", "the player's own notes for Codex can't be read, not even through a link")
        for trial in [odd, next] { if case .success? = trial.result { verify(trial.answers == 1, "\(trial.folder.lastPathComponent): one answer") } else { verify(false, "no answer: \(String(describing: trial.result))") } }
        if case .success? = hiccup.result { verify(true, "a short break of the network is no failure") } else { verify(false, "gave up on a short break") }
        for (trial, failure) in [(used, .usedUp(until: "3:41 PM")), (expired, .signedOut), (offline, .offline), (busy, .busy), (model, .gone), (flag, .outdated),
                                 (empty, .unclear), (chat, .malformed), (words, .malformed), (half, .busy), (crash, .unclear), (slow, .late), (out, .signedOut)] as [(Trial, AskFailure)] {
            verify(trial.failure == failure && trial.answers == 1, String(format: "%.1f s: ", trial.seconds) + (trial.failure?.text ?? "-"))
        }
        verify(missing == .missing, missing!.text)
        verify(out.pid == nil, "nothing is sent by somebody who isn't signed in")
        verify(expired.seconds < 3 && offline.seconds < 3, "no waiting for what won't come")
        wait(5) { !(rest + [stubborn]).contains { isAlive($0.pid) } }
        verify(!(rest + [stubborn]).contains { isAlive($0.pid) }, "no process is left, even if it ignores being told")
        verify(stopped.result == nil && stubborn.result == nil, "no word about a question that was taken back")

        let quick = Question(role: "", text: "", shape: "{}", limit: 60, effort: "low", model: "another-model")
        let told = Codex.arguments(quick, in: base).joined(separator: " "), usual = good.text("arguments").replacing("\n", with: " ")
        verify(told.contains(" -m another-model --effort low ") && usual.contains(" -m gpt-6.3-astra --effort high "), "whoever asks picks the model and the effort")
        var urgent = quick
        urgent.isUrgent = true
        verify(Codex.arguments(urgent, in: base).joined(separator: " ").contains(" --effort low --service-tier fast ") && !(told+usual).contains("--service-tier"), "only the urgent ones cost more")

        let last = Trial("last", hang), late = Trial("late", "\(yes); completes; " + hang)
        wait(4) { last.pid != nil && late.result != nil }
        verify(isAlive(late.pid) && late.answers == 1, "one has answered and is still there")
        Codex.stopAll()
        verify(Set(leftovers()).subtracting(before).isEmpty, "quitting leaves no files, even though Codex takes a moment to end")
        wait(2) { !isAlive(last.pid) && !isAlive(late.pid) }
        verify(last.pid != nil && !isAlive(last.pid) && last.result == nil && !isAlive(late.pid), "quitting the app ends both")
        wait(0.3)
        verify(Set(leftovers()).subtracting(before).isEmpty, "no files are left")
        try? FileManager.default.removeItem(at: base)

        real()
        print("OK codex")
    }

    /// What the installed Codex really sends. An update of ChatGPT can change that.
    static func real() {
        var place = Codex.place
        guard place.program != nil else { print("ChatGPT isn't installed, the real Codex is not checked"); return }
        let server = Server(), before = Set(leftovers())
        wait(3) { server.port != nil }
        let provider = "{name=\"check\",base_url=\"http://127.0.0.1:\(server.port ?? 0)/v1\",wire_api=\"responses\",request_max_retries=0,stream_max_retries=0}"
        place.extra = ["model_provider=\"check\"", "model_providers.check=" + provider]
        var result: Result<Data, AskFailure>?, late = 0.0
        var question = question
        question.isUrgent = true
        _ = Codex.ask(question, at: place) { result = $0; late = Date().timeIntervalSince(server.answered) }
        wait(25) { result != nil }
        if case .failure(.signedOut)? = result { print("ChatGPT isn't signed in, the real Codex is not checked"); return }
        guard case .success(let data)? = result else { verify(false, "the real Codex: \(String(describing: result))"); return }
        verify(data == Data(Server.reply.utf8), "the real Codex gives back the answer")
        verify(late < 1, String(format: "%.2f s after it was sent, without waiting for Codex to end", late))
        let sent = server.requests.last { $0.contains("一二三四五六七八九十") } ?? ""
        verify(sent.contains("\"service_tier\""), "it says that this one is urgent")
        verify(sent.contains(question.role), "it sends the question and the role, \(sent.count) characters with \(question.text.count) of ours")
        let home = NSHomeDirectory(), notes = (try? String(contentsOfFile: home + "/.codex/AGENTS.md", encoding: .utf8)) ?? ""
        let own = notes.split(separator: "\n").map(String.init).filter { $0.count > 12 && !$0.contains("\"") }
        let traces = [home, NSUserName() + "/", "/Users/", "AGENTS.md", "SKILL.md", base.path, FileManager.default.temporaryDirectory.path] + own
        verify(!traces.contains { sent.contains($0) || sent.contains($0.replacingOccurrences(of: "/", with: "\\/")) }, "without folders, skills or the \(own.count) lines of the player's own notes")
        verify(sent.count < question.text.count + 25_000, "and without Codex's long instructions")
        wait(12) { Set(leftovers()).subtracting(before).isEmpty }
        verify(Set(leftovers()).subtracting(before).isEmpty, String(format: "it is gone %.1f s after the answer, and its files too", Date().timeIntervalSince(server.answered)))
    }

    /// Takes a question in place of OpenAI.
    final class Server {
        static let reply = "{\"ok\":true}"
        private let listener = try! NWListener(using: .tcp, on: .any)
        private(set) var requests: [String] = []
        private(set) var answered = Date.distantPast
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
            if head.hasPrefix("POST") {
                requests.append(head + body)
                answered = .now
                let item: [String: Any] = ["type": "message", "id": "m", "role": "assistant", "content": [["type": "output_text", "text": Self.reply]]]
                let events: [[String: Any]] = [["type": "response.created", "response": ["id": "r"]], ["type": "response.output_item.done", "item": item],
                                               ["type": "response.completed", "response": ["id": "r", "usage": ["input_tokens": 1, "output_tokens": 1, "total_tokens": 2]]]]
                let text = events.map { "event: \($0["type"]!)\ndata: " + String(decoding: try! JSONSerialization.data(withJSONObject: $0), as: UTF8.self) + "\n\n" }.joined()
                reply = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nContent-Length: \(text.utf8.count)\r\nConnection: close\r\n\r\n" + text
            }
            connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
