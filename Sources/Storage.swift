import Foundation
import SQLite3

enum Paths {
    static let game = URL(fileURLWithPath: "/Applications/Hearthstone", isDirectory: true)
    static let logs = game.appendingPathComponent("Logs")
    static let prefs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/Blizzard/Hearthstone")
    #if UI_CHECK
    static let support = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TEST_SUPPORT"]!, isDirectory: true)
    #else
    static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("HearthSide")
    #endif
    static let gameID = "unity.Blizzard Entertainment.Hearthstone"
}

struct Match: Identifiable, Codable {
    var id: String
    var time: Date
    var deck: Deck?
    var data: MatchSnapshot
    var usedFallback: Bool? = nil
    var byHand: Bool? = nil // the player filled in a result that was never logged
    var isStandard: Bool { data.format == "FT_STANDARD" && ["GT_RANKED", "GT_CASUAL", "GT_FRIENDLY"].contains(data.gameType) }
    var isRanked: Bool { data.format == "FT_STANDARD" && data.gameType == "GT_RANKED" }
    var title: String { deck?.name ?? "未识别套牌" }
    var isComplete: Bool { data.outcome.isFinal }
    /// The log stops before the end of the match.
    var isCut: Bool { data.outcome == .incomplete || byHand == true }
}

extension MatchOutcome {
    var isFinal: Bool { [.won, .tied, .lost].contains(self) }
}

/// The few fields of a stored match that statistics need.
struct GameRecord: Decodable {
    struct Summary: Decodable {
        var outcome: MatchOutcome
        var opponentClass: String
        var gameType: String
        var format: String
    }
    var id: String
    var time: Date
    var deck: Deck?
    var data: Summary
    var isRanked: Bool { data.format == "FT_STANDARD" && data.gameType == "GT_RANKED" }
}

struct LocalError: LocalizedError {
    var message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Only used on the tracker's serial queue. A game can be re-read after reconnect or restart.
final class History {
    private var db: OpaquePointer?
    init(folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appendingPathComponent("history.sqlite").path
        guard sqlite3_open(path, &db) == SQLITE_OK,
              sqlite3_exec(db, "CREATE TABLE IF NOT EXISTS matches(id TEXT PRIMARY KEY, stamp REAL, body BLOB, finished INTEGER)", nil, nil, nil) == SQLITE_OK
        else { throw LocalError("无法打开本地战绩库") }
        sqlite3_busy_timeout(db, 1500)
    }
    deinit { sqlite3_close(db) }

    func save(_ game: Match) throws {
        guard game.isStandard, game.data.outcome != .playing else { return }
        let sql = """
          INSERT INTO matches VALUES(?,?,?,?)
          ON CONFLICT(id) DO UPDATE SET body=excluded.body, finished=excluded.finished
          WHERE matches.finished <= excluded.finished
          """
        let payload = try JSONEncoder().encode(game)
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw LocalError("战绩写入失败") }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, game.id, -1, copy)
        sqlite3_bind_double(stmt, 2, game.time.timeIntervalSince1970)
        _ = payload.withUnsafeBytes { sqlite3_bind_blob(stmt, 3, $0.baseAddress, Int32(payload.count), copy) }
        sqlite3_bind_int(stmt, 4, game.isComplete ? 1 : 0)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw LocalError("战绩保存失败，请检查磁盘空间") }
    }
    /// The player's word for a match whose end was never logged. Nil takes it back.
    /// Reading the same log again doesn't undo it, because that finds no result.
    func settle(_ id: String, as outcome: MatchOutcome?) throws {
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        var find: OpaquePointer?
        defer { sqlite3_finalize(find) }
        guard sqlite3_prepare_v2(db, "SELECT body FROM matches WHERE id=?", -1, &find, nil) == SQLITE_OK else { throw LocalError("无法读取战绩库") }
        sqlite3_bind_text(find, 1, id, -1, copy)
        guard sqlite3_step(find) == SQLITE_ROW, let ptr = sqlite3_column_blob(find, 0) else { throw LocalError("没有找到这局记录") }
        var game = try JSONDecoder().decode(Match.self, from: Data(bytes: ptr, count: Int(sqlite3_column_bytes(find, 0))))
        guard game.isCut else { throw LocalError("这局已有对局结果") }
        game.data.outcome = outcome ?? .incomplete
        game.byHand = outcome == nil ? nil : true
        let payload = try JSONEncoder().encode(game)
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "UPDATE matches SET body=?, finished=? WHERE id=?", -1, &stmt, nil) == SQLITE_OK else { throw LocalError("战绩写入失败") }
        _ = payload.withUnsafeBytes { sqlite3_bind_blob(stmt, 1, $0.baseAddress, Int32(payload.count), copy) }
        sqlite3_bind_int(stmt, 2, game.isComplete ? 1 : 0)
        sqlite3_bind_text(stmt, 3, id, -1, copy)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw LocalError("战绩保存失败，请检查磁盘空间") }
    }
    func recent() throws -> [Match] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT body FROM matches ORDER BY stamp DESC LIMIT 200", -1, &stmt, nil) == SQLITE_OK else {
            throw LocalError("无法读取战绩库")
        }
        var rows: [Match] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let ptr = sqlite3_column_blob(stmt, 0) else { continue }
            let d = Data(bytes: ptr, count: Int(sqlite3_column_bytes(stmt, 0)))
            if let m = try? JSONDecoder().decode(Match.self, from: d) { rows.append(m) }
        }
        return rows
    }
    /// Every ranked game, not just the recent ones. 3,000 matches take about 0.2 s.
    func ranked() throws -> [GameRecord] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT body FROM matches", -1, &stmt, nil) == SQLITE_OK else {
            throw LocalError("无法读取战绩库")
        }
        var rows: [GameRecord] = []
        let decoder = JSONDecoder()
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let ptr = sqlite3_column_blob(stmt, 0) else { continue }
            let d = Data(bytes: ptr, count: Int(sqlite3_column_bytes(stmt, 0)))
            if let game = try? decoder.decode(GameRecord.self, from: d), game.isRanked { rows.append(game) }
        }
        return rows
    }
}

/// The user's log.config already enables Power and Decks. Only opt into longer logs
/// when the separate client.config is absent, and never overwrite later user edits.
struct LogSettings {
    var game = Paths.game
    var support = Paths.support
    var client: URL { game.appendingPathComponent("client.config") }
    var marker: URL { support.appendingPathComponent("client-config-originally-absent.txt") }
    let line = "[Log]\nFileSizeLimit.Int=-1\n"
    var extended: Bool {
        guard let text = try? String(contentsOf: client, encoding: .utf8) else { return false }
        var log = false
        for raw in text.split(whereSeparator: \.isNewline) {
            let row = raw.filter { !$0.isWhitespace }
            if row.hasPrefix("[") { log = row == "[Log]" }
            if row == "Log.FileSizeLimit.Int=-1" || (log && row == "FileSizeLimit.Int=-1") { return true }
        }
        return false
    }
    var canUndo: Bool {
        (try? Data(contentsOf: client)) == Data(line.utf8) && FileManager.default.fileExists(atPath: marker.path)
    }
    func enable() throws {
        guard !extended else { return }
        guard !FileManager.default.fileExists(atPath: client.path) else {
            throw LocalError("已有自定义 client.config，保留原设置。连续对局可能受到大小限制。")
        }
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try "Original client.config absent. Remove only if unchanged.\n".write(to: marker, atomically: true, encoding: .utf8)
        try Data(line.utf8).write(to: client, options: .withoutOverwriting)
    }
    func undo() throws {
        guard canUndo else { throw LocalError("配置已被其他程序修改，已保留当前内容。") }
        try FileManager.default.removeItem(at: client)
        try? FileManager.default.removeItem(at: marker)
    }
    static var loggingOn: Bool {
        guard let file = try? String(contentsOf: Paths.prefs.appendingPathComponent("log.config"), encoding: .utf8) else { return false }
        var section = ""
        var enabled = Set<String>()
        for row in file.lowercased().split(whereSeparator: \.isNewline) {
            let text = row.filter { !$0.isWhitespace }
            if text.hasPrefix("[") { section = text }
            if text == "fileprinting=true" { enabled.insert(String(section)) }
        }
        return enabled.isSuperset(of: ["[power]", "[decks]"])
    }
}
