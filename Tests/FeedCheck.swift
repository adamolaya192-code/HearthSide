import Foundation

/// swiftc -swift-version 5 -O Sources/{Models,LogFeed}.swift Tests/FeedCheck.swift -o /tmp/FeedCheck
/// /tmp/FeedCheck ["/Applications/Hearthstone/Logs"]
@main
enum FeedCheck {
    private static let create = "GameState.DebugPrintPower() - CREATE_GAME"

    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("Hearthstone_2026_12_01_23_58_00")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let feed = LogFeed(directory: folder)
        let power = folder.appendingPathComponent("Power.log")
        let decks = folder.appendingPathComponent("Decks.log")
        var starts: [(Date, QueuedDeck?)] = [], lines: [String] = []
        var resets = 0
        func poll() throws {
            try feed.poll {
                switch $0 {
                case .start(let time, let deck): starts.append((time, deck))
                case .reset: resets += 1
                case .line(let line): lines.append(line)
                }
            }
        }
        func append(_ data: Data, to url: URL) throws {
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            try file.seekToEnd()
            try file.write(contentsOf: data)
        }
        func queue(_ time: String, _ name: String, _ code: String) -> String {
            ["Finding Game With Deck:", "### \(name)", "# Deck ID: 1", code]
                .map { "I \(time).1000000 \($0)\n" }.joined()
        }
        try poll() // Both files missing during startup.
        let first = "D 00:00:02.1234567 \(create)"
        let line = "D 00:00:02.2222222 GameState.DebugPrintPower() - 演示"
        let start = Data(("\(first)\r\nD 00:00:02.1234567 PowerTaskList.DebugPrintPower() - CREATE_GAME\n" + line).utf8)
        let cards = queue("23:59:01", "上次排队", "AAONE") +
            "I 23:59:03.1234567 Cancel Finding Game\n" +
            "I 23:59:04.1234567 Finished Editing Deck:\n" +
            "I 23:59:04.1234567 AANOTQUEUED\n" +
            queue("23:59:58", "火焰", "AATWO") +
            queue("00:03:03", "冰霜", "AATHREE")
        try Data(cards.utf8).write(to: decks)
        try start.dropLast(1).write(to: power)
        try poll()
        precondition(starts.count == 1 && starts[0].1?.code == "AATWO")
        precondition(starts[0].1?.name == "火焰" && lines == [first])
        precondition(Calendar(identifier: .gregorian).component(.day, from: starts[0].0) == 2)
        try append(start.suffix(1) + Data("\nD 00:03:09.0000000 \(create)\n".utf8), to: power)
        try poll()
        precondition(starts.count == 2 && starts[1].1?.code == "AATHREE" && lines[1] == line)
        try append(Data("D 00:06:09.0000000 \(create)\n".utf8), to: power)
        try poll()
        precondition(starts.count == 3 && starts.last?.1 == nil) // No prior deck reuse.
        let late = Data(queue("00:06:07", "新套牌", "AAFOUR").utf8)
        try append(late.dropLast(3), to: decks)
        try poll()
        precondition(resets == 0)
        try append(late.suffix(3), to: decks)
        try poll()
        precondition(resets == 1 && starts.last?.1?.code == "AAFOUR")
        let limit = "Truncating log, which has reached the size limit of 10000KB"
        try append(Data("\(limit)\n".utf8), to: power)
        try poll()
        precondition(lines.last == limit)
        try feed.poll { _ in preconditionFailure("Duplicated an event on idle poll") }

        try Data("\(first)\n".utf8).write(to: power, options: .atomic)
        try poll()
        precondition(resets == 2 && lines.last == first)
        try Data().write(to: power)
        try poll()
        precondition(resets == 3)
        try Data("I 00:07:04.1234567 Cancel Finding Game\n".utf8).write(to: decks, options: .atomic)
        try append(Data("D 00:07:08.1234567 \(create)\n".utf8), to: power)
        try poll()
        precondition(starts.last?.1 == nil)
        print("FeedCheck: incremental input, midnight, deck switching, late writes and replacement passed")
        if let path = CommandLine.arguments.dropFirst().first {
            try replay(URL(fileURLWithPath: path))
        }
    }

    private static func replay(_ directory: URL) throws {
        var total = 0, matched = 0, truncated = 0, complete = 0
        for folder in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        where folder.lastPathComponent.hasPrefix("Hearthstone_") {
            let feed = LogFeed(directory: folder)
            var starts = 0, emitted = 0
            try feed.poll {
                switch $0 {
                case .reset: preconditionFailure("Unexpected reset")
                case .start(_, let deck):
                    starts += 1
                    if let deck, !deck.code.isEmpty, !deck.name.isEmpty { matched += 1 }
                case .line(let line):
                    if line.contains(create) { emitted += 1 }
                    if line.contains("tag=STATE value=COMPLETE") { complete += 1 }
                    if line.hasPrefix("Truncating log") { truncated += 1 }
                }
            }
            precondition(starts == emitted)
            total += starts
        }
        print("FeedCheck local sessions: \(matched)/\(total) queued decks, \(complete) endings, \(truncated) truncated files")
    }
}
