import Foundation

/// One Hearthstone_<date> directory, used from a single serial queue.
final class LogFeed {
    private let decks: LineTail
    private let power: LineTail
    private let origin: LogClock
    private var powerClock: LogClock
    private var deckClock: LogClock
    private var queues: [(time: Date, deck: QueuedDeck?)] = []
    private var pendingName: String?
    private var current: (time: Date, previous: Date?, code: String?)?

    init(directory: URL) {
        decks = LineTail(directory.appendingPathComponent("Decks.log"))
        power = LineTail(directory.appendingPathComponent("Power.log"))
        let clock = LogClock(directory: directory)
        origin = clock
        powerClock = clock
        deckClock = clock
    }

    func poll(_ emit: (LogEvent) -> Void) throws {
        try decks.read(reset: {
            deckClock = origin
            queues.removeAll()
            pendingName = nil
        }) { bytes in
            readDeckLine(String(decoding: bytes, as: UTF8.self))
        }
        // The game flushes Decks and Power independently. Recover if the queue
        // record (or just its last line) arrived after CREATE_GAME.
        if let game = current, let deck = queued(at: game.time, after: game.previous),
           deck.code != game.code {
            power.rewind()
            resetPower(emit)
        }
        try power.read(reset: { resetPower(emit) }) { bytes in
            if bytes.starts(with: "Truncating log".utf8) {
                emit(.line(String(decoding: bytes, as: UTF8.self)))
                return
            }
            // Skip the level and timestamp, preserving the complete original
            // line for the engine. PowerTaskList reprints GameState events.
            guard let end = bytes.dropFirst(2).firstIndex(of: 32) else { return }
            let body = bytes[(end + 1)...]
            guard body.starts(with: "GameState.DebugPrintPower()".utf8)
                || body.starts(with: "GameState.DebugPrintGame()".utf8)
                || body.starts(with: "GameState.DebugPrintOptions()".utf8)
                || body.starts(with: "GameState.DebugPrintEntityChoices()".utf8)
                || body.starts(with: "GameState.SendChoices()".utf8)
                || body.starts(with: "GameState.DebugPrintEntitiesChosen()".utf8)
                || body.starts(with: "Spectator".utf8)
                || body.starts(with: "Begin Spectating".utf8)
                || body.starts(with: "End Spectator".utf8) else { return }
            let line = String(decoding: bytes, as: UTF8.self)
            if body.starts(with: "GameState.DebugPrintPower() - CREATE_GAME".utf8),
               let time = powerClock.resolve(line) {
                let previous = current?.time
                let deck = queued(at: time, after: previous)
                current = (time, previous, deck?.code)
                emit(.start(time: time, deck: deck))
            }
            emit(.line(line))
        }
    }

    private func resetPower(_ emit: (LogEvent) -> Void) {
        powerClock = origin
        current = nil
        emit(.reset)
    }

    private func readDeckLine(_ line: String) {
        guard let time = deckClock.resolve(line),
              let end = line.dropFirst(2).firstIndex(of: " ") else { return }
        let text = line[end...].trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("Finding Game With Deck:") {
            queues.append((time, nil))
            pendingName = "我的套牌"
        } else if text.hasPrefix("Cancel") || text.hasPrefix("Game Search Canceled")
                    || text.hasPrefix("Finished Editing Deck:") {
            queues.append((time, nil))
            pendingName = nil
        } else if let name = pendingName {
            if text.hasPrefix("###") {
                pendingName = text.dropFirst(3).trimmingCharacters(in: .whitespaces)
            } else if text.hasPrefix("AA") {
                queues[queues.count - 1].deck = QueuedDeck(name: name, code: text)
                pendingName = nil
            } else if !text.hasPrefix("#") {
                pendingName = nil
            }
        }
    }

    private func queued(at time: Date, after previous: Date?) -> QueuedDeck? {
        // Never use a deck from an earlier match or an abandoned queue.
        let cutoff = max(previous ?? .distantPast, time.addingTimeInterval(-900))
        return queues.last(where: { $0.time <= time && $0.time > cutoff })?.deck
    }
}

/// Log entries have wall-clock times only. Both files need their own day
/// counter because a queue can start before midnight and finish after it.
private struct LogClock {
    private let calendar = Calendar(identifier: .gregorian)
    private var day: Date
    private var last: TimeInterval

    init(directory: URL) {
        let parts = directory.lastPathComponent.split(separator: "_").suffix(6).compactMap { Int($0) }
        if parts.count == 6, let date = calendar.date(from:
            DateComponents(year: parts[0], month: parts[1], day: parts[2])) {
            day = date
            last = Double(parts[3] * 3600 + parts[4] * 60 + parts[5])
        } else {
            day = calendar.startOfDay(for: Date())
            last = 0
        }
    }

    mutating func resolve(_ line: String) -> Date? {
        let time = line.dropFirst(2).prefix(while: { $0 != " " }).split(separator: ":")
        guard time.count == 3, let h = Int(time[0]), (0..<24).contains(h),
              let m = Int(time[1]), (0..<60).contains(m),
              let s = Double(time[2]), (0..<60).contains(s) else { return nil }
        let seconds = Double(h * 3600 + m * 60) + s
        if seconds + 3600 < last, let next = calendar.date(byAdding: .day, value: 1, to: day) {
            day = next
        }
        last = seconds
        return day.addingTimeInterval(seconds)
    }
}

/// Byte offsets and an undecoded suffix keep split UTF-8 characters intact.
/// Size alone cannot detect a replacement or a truncate-and-regrow cycle.
private final class LineTail {
    private let url: URL
    private var inode: UInt64?
    private var modified: Date?
    private var offset: UInt64 = 0
    private var checkpoint = Data()
    private var partial: [UInt8] = []

    init(_ url: URL) { self.url = url }

    func rewind() {
        inode = nil
        modified = nil
        offset = 0
        checkpoint.removeAll()
        partial.removeAll()
    }

    func read(reset: () -> Void, line: (ArraySlice<UInt8>) -> Void) throws {
        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            let id = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value
            let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
            let date = attrs[.modificationDate] as? Date
            if id == inode, date == modified, size == offset { return }
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            if inode != nil {
                var replaced = id != inode || size < offset
                if !replaced, !checkpoint.isEmpty {
                    try file.seek(toOffset: offset - UInt64(checkpoint.count))
                    replaced = try file.read(upToCount: checkpoint.count) != checkpoint
                }
                if replaced {
                    rewind()
                    reset()
                }
            }
            inode = id
            modified = date
            try file.seek(toOffset: offset)
            while offset < size {
                let n = Int(min(size - offset, 256 * 1024))
                guard let chunk = try file.read(upToCount: n), !chunk.isEmpty else { break }
                offset += UInt64(chunk.count)
                checkpoint.append(chunk.suffix(128))
                checkpoint = Data(checkpoint.suffix(128))
                partial.append(contentsOf: chunk)
                var begin = 0
                for i in partial.indices where partial[i] == 10 {
                    let end = i > begin && partial[i - 1] == 13 ? i - 1 : i
                    if end > begin { line(partial[begin..<end]) }
                    begin = i + 1
                }
                partial.removeFirst(begin)
            }
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            if inode != nil {
                rewind()
                reset()
            }
        }
    }
}
