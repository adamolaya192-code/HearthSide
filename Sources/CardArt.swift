import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Static reference images keyed by public card ID. Hover and strip requests
/// have separate working sets, so thumbnail traffic can't block the full card.
/// What was asked for last is downloaded first, because that is on screen now.
/// Everything is downloaded once. Full cards are kept in a seventh of their original size.
final class CardArt {
    enum Format {
        case card, strip, original
        var folder: String {
            switch self {
            case .card: return "zhCN-"
            case .strip: return "tiles-"
            case .original: return "art-"
            }
        }
        var ext: String { self == .card ? ".png" : ".jpg" }
        var path: String {
            switch self {
            case .card: return "render/latest/zhCN/512x/"
            case .strip: return "tiles/"
            case .original: return "512x/"
            }
        }
    }
    static let shared = CardArt(.card)
    static let strips = CardArt(.strip)
    static let originals = CardArt(.original)
    /// Main thread only. Strips and paintings belong to one edition of the card table,
    /// a full card to what is printed on it.
    private(set) static var edition = "none"
    static func use(_ tag: String, cards: [Card] = []) {
        guard tag != edition else { return }
        edition = tag
        defer { shared.shrinkOld(cards) }
        for art in [shared,strips,originals] {
            art.cache.removeAllObjects()
            art.backoff.removeAll()
            art.spare.removeAll()
        }
        FocusedArt.reset()
    }
    private let format: Format
    private let cache = NSCache<NSString, NSImage>()
    private let root: URL
    private var folder: URL { root.appendingPathComponent(format.folder + Self.edition) }
    /// Smaller copies of the cards, named after what is printed on them.
    private var cardFolder: URL { root.appendingPathComponent("cards") }
    /// Compressing must not hold up the next picture.
    private let store = DispatchQueue(label:"local.hearthside.art.store",qos:.utility)
    private let queue: DispatchQueue
    private var backoff: [String: Date] = [:]
    private let session: URLSession
    private var pending: [String: [(NSImage?) -> Void]] = [:]

    private struct Job {
        let id: String
        var path: String
        let file: URL
        var old: URL? = nil // the original picture, as versions before 1.9.2 kept it
        var time = 0.0
        var isSpare = false
    }
    private var urgent: [Job] = [] // next one first
    private var spare: [Job] = [] // only for the disk, while nothing on screen is missing
    private var active: Set<String> = []
    private var spares = 0 // of those that are active
    private var failures = 0

    /// Checks use another folder and answer the requests themselves.
    init(_ format: Format, root: URL? = nil, answers: [AnyClass]? = nil) {
        self.format = format
        self.root = root ?? FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("HearthSide")
        queue = DispatchQueue(label:"local.hearthside.art",qos:format == .card ? .userInitiated : .utility)
        cache.countLimit = format == .strip ? 500 : 48
        let config = URLSessionConfiguration.ephemeral
        config.httpMaximumConnectionsPerHost = 6
        config.timeoutIntervalForRequest = 9
        config.timeoutIntervalForResource = 40
        config.httpShouldSetCookies = false
        if let answers { config.protocolClasses = answers }
        session = URLSession(configuration:config)
    }

    func cached(_ id: String) -> NSImage? { cache.object(forKey:id as NSString) }

    private func decode(_ data: Data) -> CGImage? {
        guard data.count > 512, data.count < 4_000_000,
              let src = CGImageSourceCreateWithData(data as CFData,nil),
              let image = CGImageSourceCreateImageAtIndex(src,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary),
              image.width >= 128, image.height >= (format == .strip ? 32 : 200)
        else { return nil }
        return image
    }

    private static func isPlain(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95 }
    }
    private func job(_ card: Card) -> Job {
        let id = card.id, plain = folder.appendingPathComponent(id + format.ext)
        guard format == .card else { return Job(id:id,path:format.path + id + format.ext,file:plain) }
        return Job(id:id,path:format.path + id + format.ext,file:cardFolder.appendingPathComponent(Self.name(card,card.info)),old:plain)
    }
    /// The same card keeps its name when the table is updated. If the game changes what is
    /// printed on it, it gets another one, and its picture is downloaded again.
    static func name(_ card: Card, _ info: CardInfo?) -> String {
        let numbers = [card.cost,info?.attack,info?.health,info?.durability,info?.armor].map { $0.map(String.init) ?? "-" }
        let words = [card.name,card.type,card.cardClass,info?.text ?? "",info?.rarity ?? "",info?.school ?? "",info?.runes ?? "",
                     (info?.races ?? []).sorted().joined(separator:"+"),(info?.classes ?? []).sorted().joined(separator:"+")]
        // FNV-1a, because Swift's own hashes differ from one launch to the next.
        let hash = (numbers+words).joined(separator:"\u{1F}").utf8.reduce(0xcbf29ce484222325 as UInt64) { ($0^UInt64($1)) &* 0x100000001b3 }
        return card.id+"-"+String(hash,radix:16)+".heic"
    }
    /// Looks the same at the size on screen, but takes about 70 instead of 490 KB.
    private static func compress(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data,UTType.heic.identifier as CFString,1,nil) else { return nil }
        CGImageDestinationAddImage(target,image,[kCGImageDestinationLossyCompressionQuality:0.85] as CFDictionary)
        return CGImageDestinationFinalize(target) ? data as Data : nil
    }
    private func read(_ job: Job) -> CGImage? {
        // The old file goes away once there is a smaller one, which can be right now.
        for file in [job.file,job.old,job.file].compactMap({ $0 }) {
            if let image = (try? Data(contentsOf:file)).flatMap(decode) { return image }
        }
        return nil
    }
    /// On the store queue. Whatever can't be compressed is kept as it came.
    @discardableResult private func save(_ image: CGImage, _ data: Data, _ job: Job) -> Bool {
        let fm = FileManager.default, folder = job.file.deletingLastPathComponent()
        try? fm.createDirectory(at:folder,withIntermediateDirectories:true)
        guard format == .card else { return (try? data.write(to:job.file,options:.atomic)) != nil }
        let small = Self.compress(image).flatMap { decode($0) == nil ? nil : $0 } ?? data
        guard (try? small.write(to:job.file,options:.atomic)) != nil else { return false }
        for name in (try? fm.contentsOfDirectory(atPath:folder.path)) ?? [] where name.hasPrefix(job.id+"-") && name != job.file.lastPathComponent {
            try? fm.removeItem(at:folder.appendingPathComponent(name)) // how the card looked before
        }
        return true
    }
    /// Replaces the originals that versions before 1.9.2 kept, one by one.
    func shrinkOld(_ cards: [Card]) {
        #if UI_CHECK
        guard root.path.hasPrefix(Paths.support.path) else { return } // not those of the installed version
        #endif
        let fm = FileManager.default, folder = folder
        guard format == .card, let names = try? fm.contentsOfDirectory(atPath:folder.path) else { return }
        let old = Set(names)
        let jobs = cards.filter { Self.isPlain($0.id) && old.contains($0.id+format.ext) }.map { job($0) }
        store.async { [self] in
            for job in jobs {
                autoreleasepool {
                    guard let file = job.old, let data = try? Data(contentsOf:file), let image = decode(data) else { return }
                    if fm.fileExists(atPath:job.file.path) || save(image,data,job) { try? fm.removeItem(at:file) }
                }
            }
            if (try? fm.contentsOfDirectory(atPath:folder.path))?.isEmpty == true { try? fm.removeItem(at:folder) }
        }
    }
    private func finish(_ id: String, bitmap: CGImage?) {
        let image = bitmap.map { NSImage(cgImage:$0,size:.zero) }
        if let image { cache.setObject(image,forKey:id as NSString) }
        else { backoff[id] = .now.addingTimeInterval(60) }
        pending.removeValue(forKey:id)?.forEach { $0(image) }
    }

    /// Main thread only, like everything here except reading and decoding.
    func lookup(_ card: Card, completion:@escaping (NSImage?) -> Void) {
        let id = card.id
        guard card.dbfId > 0, Self.isPlain(id), (backoff[id] ?? .distantPast) < .now else { completion(nil); return }
        if let img = cached(id) { completion(img); return }
        if pending[id] != nil {
            pending[id]?.append(completion)
            // Somebody came back to it, so it is as urgent as a new one.
            if let i = urgent.firstIndex(where: { $0.id == id }) { ask(for:urgent.remove(at:i)) }
            return
        }
        pending[id] = [completion]
        let job = job(card)
        queue.async { [self] in
            let bitmap = read(job)
            DispatchQueue.main.async { [self] in
                if let bitmap { finish(id,bitmap:bitmap) }
                else if pending[id] != nil, !active.contains(id) { ask(for:job) }
            }
        }
    }
    /// Keep files ready that somebody will probably want to see. Slow connections need
    /// several seconds for a page of cards.
    func prepare(_ cards: [Card], first: Bool = false) {
        #if !UI_CHECK
        let jobs = cards.filter { $0.dbfId > 0 && Self.isPlain($0.id) && backoff[$0.id] == nil }.map { job($0) }
        queue.async { [self] in
            let missing = jobs.filter { job in ![job.file,job.old].contains { $0.map { FileManager.default.fileExists(atPath:$0.path) } ?? false } }
            DispatchQueue.main.async { [self] in
                let ids = Set(missing.map(\.id))
                spare = first ? missing+spare.filter { !ids.contains($0.id) } : missing
                failures = 0
                next()
            }
        }
        #endif
    }

    private func ask(for job: Job) {
        var job = job
        job.time = ProcessInfo.processInfo.systemUptime
        job.isSpare = false
        // Cards that appear together keep their order, in front of everything older.
        urgent.insert(job,at:urgent.firstIndex { job.time-$0.time > 0.25 } ?? urgent.count)
        next()
    }
    private func next() {
        while active.count-spares < 5, !urgent.isEmpty {
            let job = urgent.removeFirst()
            if !active.contains(job.id) { fetch(job) }
        }
        while urgent.isEmpty, active.count < 2, !spare.isEmpty {
            var job = spare.removeFirst()
            guard !active.contains(job.id), pending[job.id] == nil else { continue }
            job.isSpare = true
            fetch(job)
        }
    }
    private func fetch(_ job: Job) {
        guard let url = URL(string:"https://art.hearthstonejson.com/v1/" + job.path) else { finish(job.id,bitmap:nil); return }
        var request = URLRequest(url:url)
        if job.isSpare {
            // Not through a phone, or with Low Data Mode.
            request.allowsExpensiveNetworkAccess = false
            request.allowsConstrainedNetworkAccess = false
            spares += 1
        }
        active.insert(job.id)
        let task = session.dataTask(with:request) { [self] data,res,_ in
            queue.async { [self] in
                let status = (res as? HTTPURLResponse)?.statusCode
                let bitmap = status == 200 ? data.flatMap(decode) : nil
                if let bitmap, let data { store.async { [self] in save(bitmap,data,job) } }
                DispatchQueue.main.async { [self] in
                    active.remove(job.id)
                    if job.isSpare {
                        spares -= 1
                        failures = res == nil ? failures+1 : 0
                        if failures >= 4 { spare.removeAll() } // offline, so leave it for another time
                        if status == 404 { backoff[job.id] = .distantPast } // there is none, so don't look again
                    }
                    var other = job
                    other.path = "256x/" + job.id + ".jpg"
                    if bitmap == nil, format == .strip, status == 404 || status == 200, other.path != job.path { ask(for:other) }
                    // Somebody wants to see it by now, so any connection will do.
                    else if job.isSpare, res == nil, pending[job.id] != nil { ask(for:job) }
                    else if !job.isSpare || pending[job.id] != nil { finish(job.id,bitmap:bitmap) }
                    next()
                }
            }
        }
        task.priority = job.isSpare ? URLSessionTask.lowPriority : URLSessionTask.defaultPriority
        task.resume()
    }
}

/// The small strip doubles as a reference for where to show the larger art.
/// Matching runs away from AppKit and is shared by every row with the same ID.
struct FocusedArt {
    let image: NSImage
    let focus: ArtFocus
    private static let work = DispatchQueue(label:"local.hearthside.focus",qos:.utility)
    private static var positions: [String:ArtFocus] = [:]
    private static var missed = Set<String>()
    private static var waiting: [String:[(FocusedArt) -> Void]] = [:]

    static func reset() {
        positions.removeAll()
        missed.removeAll()
    }
    static func cached(_ id: String) -> FocusedArt? {
        guard let position = positions[id],let image = CardArt.originals.cached(id) else { return nil }
        return FocusedArt(image:image,focus:position)
    }
    static func lookup(_ card:Card, tile:NSImage, completion:@escaping (FocusedArt) -> Void) {
        let id = card.id
        guard !missed.contains(id),tile.size.width > 3*tile.size.height else { return }
        if let ready = cached(id) { completion(ready); return }
        if waiting[id] != nil { waiting[id]?.append(completion); return }
        waiting[id] = [completion]
        CardArt.originals.lookup(card) { image in
            guard let image else { waiting[id] = nil; return }
            func finish(_ focus:ArtFocus?) {
                let listeners = waiting.removeValue(forKey:id)
                guard let focus else { missed.insert(id); return }
                positions[id] = focus
                let result = FocusedArt(image:image,focus:focus)
                listeners?.forEach { $0(result) }
            }
            if let position = positions[id] { finish(position); return }
            guard let reference = tile.cgImage(forProposedRect:nil,context:nil,hints:nil),
                  let original = image.cgImage(forProposedRect:nil,context:nil,hints:nil) else { finish(nil); return }
            work.async {
                let focus = ArtFocus.locate(tile:reference,art:original)
                DispatchQueue.main.async { finish(focus) }
            }
        }
    }
}
