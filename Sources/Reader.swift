import Foundation

/// A single client launch may contain several matches. Parse each game once, then
/// replace the snapshot only when new game events arrive.
final class Session {
    let directory: URL
    let feed: LogFeed
    let catalog: Catalog
    private var engine: Engine?
    private(set) var current: Match?
    private var saved = false
    private(set) var cut = false
    private var spectating = false

    init(_ directory: URL, catalog: Catalog) {
        self.directory = directory
        self.feed = LogFeed(directory: directory)
        self.catalog = catalog
    }

    @discardableResult
    func read(closing: Bool, fallback: Deck? = nil, save: (Match) -> Void) throws -> Bool {
        var changed = false
        func flush(_ close: Bool) {
            guard !saved, var m = current, let engine else { return }
            m.data = engine.snapshot()
            if m.data.outcome == .playing && (cut || close) {
                m.data.outcome = engine.result ?? .incomplete
            }
            if m.data.outcome != .playing { (m.data.clock, m.data.combat, m.data.position) = (nil, nil, nil) }
            if m.data.outcome == .incomplete {
                m.data.warning = cut ? "日志达到大小上限，后续未记录" : "未读到对局结果"
            }
            current = m
            if m.data.outcome != .playing && !spectating && m.isStandard {
                save(m)
                saved = true
            }
        }
        try feed.poll { event in
            changed = true
            switch event {
            case .reset:
                current = nil
                engine = nil
                saved = false
                cut = false
                spectating = false
            case let .start(time, queued):
                flush(true)
                let automatic = queued.flatMap { try? catalog.decode($0.code, name: $0.name) }
                let deck = automatic ?? fallback
                engine = Engine(catalog: catalog, deck: deck)
                let id = directory.lastPathComponent + "-" + String(Int64(time.timeIntervalSince1970 * 1000))
                current = Match(id: id, time: time, deck: deck, data: MatchSnapshot(), usedFallback: automatic == nil && deck != nil)
                saved = false
            case .line(let line):
                if line.contains("Begin Spectating") || line.contains("Begin Spectator") { spectating = true }
                if line.contains("End Spectator") || line.contains("End Spectating") { spectating = false }
                if line.hasPrefix("Truncating log") { cut = true }
                if !saved { engine?.consume(line) }
            }
        }
        if changed || closing { flush(closing) }
        return changed
    }
    var live: Match? {
        guard !spectating, let m = current, m.isStandard, m.data.outcome == .playing else { return nil }
        return m
    }
}

struct Update {
    var history: [Match]?
    var ranked: [GameRecord]?
    var live: Match?
    var changed = false
    var cut = false
    var hasSession = false
    var error: String?
}

/// The UI schedules polls on a serial worker. Historical matches never drive live panels.
final class Reader {
    let root: URL
    let db: History
    let catalog: Catalog
    private var feed: Session?
    private var started = false
    private var lastLaunch: Date?
    private var nextScan = Date.distantPast
    private var previousFallback: String?
    private var candidates = [URL]()

    init(cards: URL, logs: URL = Paths.logs, folder: URL = Paths.support) throws {
        root = logs
        db = try History(folder: folder)
        catalog = try Catalog(url: cards)
    }
    private func scan() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey, .isDirectoryKey])
            .filter { $0.lastPathComponent.hasPrefix("Hearthstone_") && (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    func poll(launch: Date?, fallback: Deck? = nil) throws -> Update {
        var u = Update()
        var reload = !started
        func save(_ m: Match) {
            do { try db.save(m); reload = true }
            catch { u.error = error.localizedDescription }
        }
        if !started || Date() > nextScan || launch != lastLaunch {
            candidates = try scan()
            nextScan = .now.addingTimeInterval(2)
        }
        let active: URL? = launch.flatMap { since in
            candidates.last.flatMap { dir in
                let stamp = try? dir.resourceValues(forKeys: [.creationDateKey]).creationDate
                return (stamp ?? .distantPast) >= since.addingTimeInterval(-3) ? dir : nil
            }
        }
        if active != feed?.directory || launch != lastLaunch {
            if let feed { _ = try? feed.read(closing: true, save: save) }
            feed = nil
            u.changed = true
        }
        if !started {
            for dir in candidates where dir != active && FileManager.default.fileExists(atPath: dir.appendingPathComponent("Power.log").path) {
                do { try Session(dir, catalog: catalog).read(closing: true, save: save) }
                catch { u.error = "部分历史日志无法读取" }
            }
            started = true
        }
        if let active {
            if feed == nil || previousFallback != fallback?.code {
                feed = Session(active, catalog: catalog)
                u.changed = true
            }
            if try feed!.read(closing: false, fallback: fallback, save: save) { u.changed = true }
            u.hasSession = true
            u.live = feed?.live
            u.cut = feed?.cut ?? false
        }
        previousFallback = fallback?.code
        lastLaunch = launch
        if reload {
            u.history = try db.recent()
            u.ranked = try db.ranked()
        }
        return u
    }
}
