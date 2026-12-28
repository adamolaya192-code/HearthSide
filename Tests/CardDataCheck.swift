import Foundation

/// swiftc -swift-version 5 -O Sources/{Models,Catalog,CardDetails,CardData,Storage}.swift Tests/CardDataCheck.swift -o /tmp/CardDataCheck
/// /tmp/CardDataCheck [downloaded cards.json]
/// Downloads the public table named in Resources/source.json when no file is given.
/// Every write goes to a disposable folder.
@main
enum CardDataCheck {
    static func verify(_ ok: Bool, _ message: String = "Card data check failed", line: UInt = #line) {
        if !ok { preconditionFailure(message, line: line) }
    }

    static func main() throws {
        let fm = FileManager.default
        let resources = URL(fileURLWithPath: "Resources")
        guard let bundled = CardData.Package(resources) else { preconditionFailure("Missing source.json") }
        let input = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0) }
            ?? URL(string: "https://api.hearthstonejson.com/v1/\(bundled.source.tag)/zhCN/cards.json")!
        let json = try Data(contentsOf: input)

        // The app and Tools/update_cards.py must produce the same table.
        let (table, details) = try CardData.convert(json)
        let expected = try String(contentsOf: bundled.cards, encoding: .utf8).split(separator: "\n")
        let rows = table.split(separator: "\n")
        verify(rows.count == expected.count && Set(rows) == Set(expected), "Card tables differ")
        let known = try JSONDecoder().decode([String: CardInfo].self, from: Data(contentsOf: bundled.details))
        verify(details.count == known.count)
        for (id, info) in known { verify(details[id] == info, "Details differ for \(id)") }
        print("Conversion matches the Python tool for \(rows.count) cards")

        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: temp) }
        let folder = temp.appendingPathComponent("cards")
        func leftovers() throws -> [String] { try fm.contentsOfDirectory(atPath: temp.path).filter { $0 != "cards" } }
        let old = Date(timeIntervalSince1970: 1_000_000_000), new = Date(timeIntervalSince1970: 4_000_000_000)
        let first = try CardData.install(json, etag: "W/\"abc-1\"", modified: old, to: folder)
        let map = try Catalog(url: first.cards).card(id: "TLC_464")!
        verify(first.source.tag == "abc1" && CardDetails(url: first.details).lookup(map) != nil)
        // Newer data wins, whether it was downloaded or shipped with the app.
        verify(CardData.available(bundle: resources, downloads: folder).map(\.source.tag) == [bundled.source.tag, "abc1"])
        _ = try CardData.install(json, etag: "\"def-2\"", modified: new, to: folder)
        verify(CardData.available(bundle: resources, downloads: folder).map(\.source.tag) == ["def2", bundled.source.tag])
        verify(try leftovers().isEmpty)
        // A broken or shortened download leaves the installed copy alone.
        let short = Data(#"[{"id":"A","dbfId":1,"name":"甲"},{"id":5},{"id":"B","dbfId":1,"name":"乙"}]"#.utf8)
        for bad in [Data("<html>".utf8), Data("{}".utf8), json.prefix(json.count / 2), short] {
            let result = try? CardData.install(bad, etag: "bad", modified: new, to: folder)
            verify(result == nil && CardData.Package(folder)?.source.tag == "def2")
        }
        verify(try leftovers().isEmpty)
        verify(try CardData.convert(short).details.count == 1, "One bad entry must only drop itself")
        verify(CardData.available(bundle: temp, downloads: temp).isEmpty)
        verify(CardSource.version("W/\"x-2\"") == CardSource.version("\"x-2\""))
        print("Install, replacement and rejection passed")

        // The live service. No newer table is the usual answer.
        func update(from source: CardSource) throws -> CardData.Package? {
            let done = DispatchSemaphore(value: 0)
            var result: Result<CardData.Package?, Error>!
            CardData.update(from: source, to: folder) { result = $0; done.signal() }
            done.wait()
            return try result.get()
        }
        let current = try update(from: bundled.source)
        print("Online:", current.map { "newer data from \($0.source.modified)" } ?? "bundled data is the latest")
        let stale = CardSource(tag: "old", etag: "\"old\"", modified: old)
        guard let fresh = try update(from: stale) else { preconditionFailure("Outdated data wasn't replaced") }
        verify(fresh.source.modified >= bundled.source.modified && CardData.Package(folder)?.source == fresh.source)
        verify(try update(from: fresh.source) == nil, "The same table was installed twice")
        print("Online update passed, tag \(fresh.source.tag)")
    }
}
