import AppKit
import ImageIO

/// Answers instead of the picture server, and counts what was asked for.
final class PictureServer: URLProtocol {
    static var asked: [String] = []
    static var picture = Data()
    static var isDown = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let id = request.url!.deletingPathExtension().lastPathComponent, down = Self.isDown
        DispatchQueue.main.async { Self.asked.append(id) }
        guard !down else { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        let found = id != "NONE_1"
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: found ? 200 : 404, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        if found { client?.urlProtocol(self, didLoad: Self.picture) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// Every picture is downloaded once and kept small. Needs no network; everything it writes goes to TEST_SUPPORT.
@main
enum ArtCheck {
    static func main() throws {
        func verify(_ ok: Bool, _ detail: String) {
            print(ok ? "OK" : "Failed:", detail)
            if !ok { exit(1) }
        }
        func wait(_ detail: String, until done: () -> Bool) {
            let limit = Date().addingTimeInterval(10)
            while !done() && limit > .now { RunLoop.main.run(until: .now.addingTimeInterval(0.02)) }
            verify(done(), detail)
        }
        let fm = FileManager.default, root = Paths.support.appendingPathComponent("pictures"), small = root.appendingPathComponent("cards")
        try? fm.removeItem(at: root)

        // As large as a real one: a transparent border around something that is hard to compress.
        let bitmap = CGContext(data: nil, width: 512, height: 776, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        var seed: UInt32 = 7
        func random() -> CGFloat { seed = seed &* 1_664_525 &+ 1_013_904_223; return CGFloat(seed >> 16)/65535 }
        for x in stride(from: 40, to: 470, by: 3) { for y in stride(from: 50, to: 720, by: 3) {
            bitmap.setFillColor(red: CGFloat(x)/512+0.05*random(), green: CGFloat(y)/776+0.05*random(), blue: 0.4+0.05*random(), alpha: 1)
            bitmap.fill(CGRect(x: x, y: y, width: 3, height: 3))
        } }
        PictureServer.picture = NSBitmapImageRep(cgImage: bitmap.makeImage()!).representation(using: .png, properties: [:])!
        let original = PictureServer.picture.count

        func details(_ text: String) throws -> CardDetails {
            let file = Paths.support.appendingPathComponent("art-details.json")
            let info = CardInfo(text: text, attack: 2, health: 6, durability: nil, armor: nil, rarity: "EPIC")
            try fm.createDirectory(at: Paths.support, withIntermediateDirectories: true)
            try JSONEncoder().encode(["RAT_1": info, "OLD_1": info, "OLD_10": info, "NONE_1": info]).write(to: file)
            return CardDetails(url: file)
        }
        func card(_ id: String) -> Card { Card(id: id, dbfId: 1, name: "卑劣的脏鼠", cost: 2, cardClass: "NEUTRAL", type: "MINION") }
        func files() -> [String] { ((try? fm.contentsOfDirectory(atPath: small.path)) ?? []).sorted() }
        func size(_ name: String) -> Int { ((try? fm.attributesOfItem(atPath: small.appendingPathComponent(name).path))?[.size] as? Int) ?? 0 }
        /// A new one each time, as after a restart: nothing is left in memory.
        func look(_ id: String) -> NSImage? {
            let art = CardArt(.card, root: root, answers: [PictureServer.self])
            var answer: NSImage??
            art.lookup(card(id)) { answer = .some($0) }
            wait("answer for \(id)") { answer != nil }
            return answer!
        }
        CardDetails.shared = try details("嘲讽。战吼：使你的对手随机从手牌中召唤一个随从。")
        CardArt.use("1")

        verify(look("RAT_1") != nil && PictureServer.asked == ["RAT_1"], "the first look downloads the card")
        wait("it is kept") { files().count == 1 }
        let first = files()[0]
        verify(size(first)*3 < original, "and takes \(size(first)/1024) instead of \(original/1024) KB")
        let kept = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(small.appendingPathComponent(first) as CFURL, nil)!, 0, nil)!
        verify(kept.width == 512 && kept.height == 776 && ![.none, .noneSkipLast, .noneSkipFirst].contains(kept.alphaInfo), "same size, still without a background")
        verify(look("RAT_1") != nil && PictureServer.asked.count == 1, "the second look needs no download")
        CardArt.use("2")
        CardDetails.shared = try details("嘲讽。战吼：使你的对手随机从手牌中召唤一个随从。")
        verify(look("RAT_1") != nil && PictureServer.asked.count == 1, "nor does it after an update of the card data")
        PictureServer.isDown = true
        verify(look("RAT_1") != nil && PictureServer.asked.count == 1, "nor without a connection")

        // Only a card that has changed is downloaded again, and its old picture goes away.
        CardDetails.shared = try details("嘲讽。")
        verify(look("RAT_1") == nil && files() == [first], "a changed card doesn't show its old picture")
        PictureServer.isDown = false
        verify(look("RAT_1") != nil && PictureServer.asked.count == 3, "a changed card is downloaded again")
        wait("in place of the old one") { files().count == 1 && files()[0] != first }
        try Data("broken".utf8).write(to: small.appendingPathComponent(files()[0]))
        verify(look("RAT_1") != nil && PictureServer.asked.count == 4, "so is one whose file is broken")
        verify(look("NONE_1") == nil && !files().contains { $0.hasPrefix("NONE") }, "nothing is kept for a card without a picture")

        // What earlier versions kept is used as it is, and then made smaller without a download.
        let old = root.appendingPathComponent("zhCN-2")
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        for id in ["OLD_1", "OLD_10"] { try PictureServer.picture.write(to: old.appendingPathComponent(id+".png")) }
        let before = PictureServer.asked.count
        verify(look("OLD_1") != nil && PictureServer.asked.count == before, "an original from an earlier version is shown")
        let art = CardArt(.card, root: root, answers: [PictureServer.self])
        art.shrinkOld(["OLD_1", "OLD_10", "RAT_1"].map(card))
        wait("the originals are gone") { !fm.fileExists(atPath: old.path) }
        verify(files().filter { $0.hasPrefix("OLD_1-") || $0.hasPrefix("OLD_10-") }.count == 2 && files().allSatisfy { size($0)*3 < original }, "each has a small copy: \(files())")
        verify(look("OLD_1") != nil && look("OLD_10") != nil && PictureServer.asked.count == before, "which needs no download either")
        print("OK pictures")
    }
}
