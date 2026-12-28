import AppKit
import SwiftUI

extension MatchOutcome {
    var label: String {
        switch self {
        case .won: return "胜利"
        case .lost: return "落败"
        case .playing: return "对局中"
        case .incomplete: return "未记完"
        case .tied: return "平局"
        }
    }
}

extension MatchSnapshot {
    var opponent: String {
        HeroClass.name(opponentClass) ?? (opponentClass.isEmpty ? "对手" : opponentClass)
    }
    var sortedRemaining: [(Card, Int)] { Array(remaining).sorted(by: cardOrder) }
}

func cardOrder(_ lhs: (Card, Int), _ rhs: (Card, Int)) -> Bool {
    // A card missing from the table has no known cost. Keep it below the others.
    let a = lhs.0.dbfId == 0 ? Int.max : lhs.0.cost, b = rhs.0.dbfId == 0 ? Int.max : rhs.0.cost
    return a == b ? lhs.0.dbfId < rhs.0.dbfId : a < b
}

final class AppState: ObservableObject {
    @Published var history: [Match] = []
    @Published var stats = Stats([])
    @Published var showStats = false { didSet { if showStats { showCounter = false } } }
    @Published var showCounter = false { didSet { if showCounter { showStats = false } } }
    let ai: AgentDesk // which one gets the questions
    let counter = CounterDesk()
    @Published var live: Match? { didSet { followTurn() } }
    @Published var selected: String?
    @Published var busy = true
    @Published var running = false
    @Published var hasSession = false
    @Published var cut = false
    @Published var error: String?
    @Published var message: String?
    @Published var fallback: Deck?
    @Published var preview = false
    @Published var keysOK = true
    @Published var extended = LogSettings().extended
    @Published var logging = LogSettings.loggingOn
    @Published var animateDraws = !UserDefaults.standard.bool(forKey: "disableDraws") {
        didSet { UserDefaults.standard.set(!animateDraws, forKey: "disableDraws"); refresh?() }
    }
    @Published var hoverCards = !UserDefaults.standard.bool(forKey: "disableHover") {
        didSet { UserDefaults.standard.set(!hoverCards, forKey: "disableHover"); refresh?() }
    }
    @Published var showRelated = !UserDefaults.standard.bool(forKey: "disableRelated") {
        didSet { UserDefaults.standard.set(!showRelated, forKey: "disableRelated"); refresh?() }
    }
    /// Off until the player turns it on, because it sends the match to the company of the AI.
    @Published var adviceOn = UserDefaults.standard.bool(forKey: "adviceOn") {
        didSet { UserDefaults.standard.set(adviceOn, forKey: "adviceOn"); followTurn(); refresh?() }
    }
    /// Whether it waits for a click, instead of asking by itself in our turn.
    @Published var adviceByClick = UserDefaults.standard.bool(forKey: "adviceByClick") {
        didSet { UserDefaults.standard.set(adviceByClick, forKey: "adviceByClick"); followSettings() }
    }
    let advisor = Advisor(isAutomatic: !UserDefaults.standard.bool(forKey: "adviceByClick") && !UserDefaults.standard.bool(forKey: "panelsOff"))
    @Published var panelsOn = !UserDefaults.standard.bool(forKey: "panelsOff") {
        didSet { UserDefaults.standard.set(!panelsOn, forKey: "panelsOff"); followSettings(); refresh?() }
    }
    @Published var locked = true { didSet { refresh?() } }
    static let scales = 0.8...1.5
    @Published var scale = min(scales.upperBound, max(scales.lowerBound, UserDefaults.standard.object(forKey: "size") as? Double ?? 1)) {
        didSet { UserDefaults.standard.set(scale, forKey: "size"); refresh?() }
    }
    @Published var opacity = UserDefaults.standard.object(forKey: "opacity") as? Double ?? 0.94 {
        didSet { UserDefaults.standard.set(opacity, forKey: "opacity"); refresh?() }
    }
    @Published var cardSource: CardSource?
    @Published var cardNote: String?
    @Published var updatingCards = false
    @Published private(set) var starting = false // the game was asked for and isn't there yet
    private var call: GameCall?
    @Published private(set) var trouble: String? // with the last thing that the player asked for
    init(ai: AgentDesk = AgentDesk()) {
        self.ai = ai
        counter.ask = ai.asker(.counter)
        advisor.ask = ai.asker(.advice)
        advisor.planner.ask = ai.asker(.advice, isTimed: false)
        advisor.planner.past = { [weak self] in self?.history ?? [] }
        ai.changed = { [weak self] in if $0 == .advice { self?.advisor.goOn() } }
    }
    var refresh: (() -> Void)?
    var resetLayout: (() -> Void)?
    private let queue = DispatchQueue(label: "local.hearthside.reader", qos: .userInitiated)
    private var reader: Reader?
    private var polling = false
    private var initialized = false
    private var timer: Timer?
    private var previousLaunch: Date?
    private var nextIdleCheck = Date.distantPast
    private var client: NSRunningApplication?
    private var nextProcessCheck = Date.distantPast

    var current: Match? {
        if let selected, let match = history.first(where: { $0.id == selected }) { return match }
        return live ?? history.first(where: { $0.isComplete }) ?? history.first
    }
    var previewMatch: Match? {
        if let live { return live }
        if let deck = fallback {
            var snap = MatchSnapshot()
            snap.remaining = deck.cards
            snap.myDeckCount = deck.cards.values.reduce(0,+)
            return Match(id: "manual", time: Date(), deck: deck, data: snap)
        }
        return current
    }
    var status: String {
        if busy { return "读取本地记录" }
        if error != nil { return "日志读取异常" }
        if !logging { return "未开启日志" }
        if cut { return "日志已中断" }
        if live != nil { return "正在记牌" }
        return running ? (hasSession ? "等待标准对局" : "正在连接炉石") : starting ? "正在启动炉石" : "等待炉石启动"
    }
    var notice: String? {
        if let error { return error }
        if let trouble { return trouble }
        if !logging { return "请检查炉石 log.config 中的 Power 和 Decks 记录设置" }
        if cut { return "日志已达上限，退出炉石后可在设置中开启长日志" }
        if !extended { return "长日志未开启，连续对局可能中断" }
        if !keysOK { return "快捷键被占用，可通过菜单栏操作浮窗" }
        return nil
    }
    func start() {
        let events = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            events.addObserver(self, selector: #selector(applicationChanged(_:)), name: name, object: nil)
        }
        // A question to an AI mustn't outlive the app.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in Errand.stopAll() }
        tick()
        let timer = Timer(timeInterval: 0.38, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = 0.07
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    static var game: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: Paths.gameID).first
        ?? NSWorkspace.shared.runningApplications.first(where: { $0.activationPolicy == .regular && $0.bundleURL?.lastPathComponent == "Hearthstone.app" })
    }
    @objc private func applicationChanged(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier == Paths.gameID || app.bundleURL?.lastPathComponent == "Hearthstone.app" else { return }
        client = note.name == NSWorkspace.didLaunchApplicationNotification ? app : nil
        nextProcessCheck = Date.now.addingTimeInterval(12)
        tick()
    }
    func tick() {
        guard !polling else { return }
        if client?.isTerminated == true { client = nil; nextProcessCheck = .distantPast }
        if client == nil && nextProcessCheck <= .now {
            client = Self.game
            nextProcessCheck = Date.now.addingTimeInterval(12)
        }
        let launch: Date? = client.map { $0.launchDate ?? previousLaunch ?? Date() }
        if launch != previousLaunch {
            previousLaunch = launch
            running = launch != nil
            extended = LogSettings().extended
            logging = LogSettings.loggingOn
            if running {
                call?.stop()
                starting = false
                trouble = nil
                endPreview()
            } else { fallback = nil }
        }
        if initialized && launch == nil && !hasSession && (error == nil || nextIdleCheck > .now) { return }
        if launch == nil { nextIdleCheck = .now.addingTimeInterval(6) }
        let manual = fallback
        polling = true
        queue.async {
            do {
                var spare = manual
                if self.reader == nil {
                    let (reader, package) = try Self.open()
                    self.reader = reader
                    if let manual { spare = (try? reader.catalog.decode(manual.code, name: manual.name)) ?? manual }
                    let details = CardDetails(url: package.details), deck = spare
                    let related = Related(catalog: reader.catalog, details: details), cards = Array(reader.catalog.all)
                    let book = CardBook(catalog: reader.catalog, related: related, details: details)
                    DispatchQueue.main.async {
                        CardDetails.shared = details
                        Related.shared = related
                        self.counter.book = book
                        self.advisor.planner.book = book
                        CardArt.use(package.source.tag,cards:cards)
                        self.cardSource = package.source
                        if self.fallback?.code == deck?.code { self.fallback = deck }
                    }
                }
                let update = try self.reader!.poll(launch: launch, fallback: spare)
                DispatchQueue.main.async { self.apply(update) }
            } catch {
                let reason = error.localizedDescription
                DispatchQueue.main.async {
                    self.polling = false
                    if self.busy { self.busy = false }
                    if self.error != reason { self.error = reason; self.refresh?() }
                }
            }
        }
    }
    /// Fall back to the bundled table if a downloaded one can't be read.
    private static func open() throws -> (Reader, CardData.Package) {
        var failure: Error = LocalError("缺少内置中文卡表")
        for package in CardData.available() {
            do { return (try Reader(cards: package.cards), package) }
            catch { failure = error }
        }
        throw failure
    }
    func updateCards() {
        guard !updatingCards, let cardSource else { return }
        updatingCards = true
        cardNote = "正在检查…"
        CardData.update(from: cardSource) { result in
            DispatchQueue.main.async {
                self.updatingCards = false
                switch result {
                case .success(nil): self.cardNote = "已经是最新的卡牌数据。"
                case .failure(let error): self.cardNote = error.localizedDescription
                case .success:
                    self.cardNote = "卡牌数据已更新，正在使用。"
                    // Reopen the tracker with the new table. It reads the current match
                    // and the remaining logs again, so earlier unknown cards are resolved.
                    self.queue.async {
                        self.reader = nil
                        DispatchQueue.main.async { self.initialized = false; self.tick() }
                    }
                }
            }
        }
    }
    func apply(_ update: Update) {
        initialized = true
        polling = false
        if busy { busy = false }
        if let h = update.history { history = h }
        if let games = update.ranked { stats = Stats(games) }
        if error != update.error { error = update.error }
        if hasSession != update.hasSession { hasSession = update.hasSession }
        if cut != update.cut { cut = update.cut }
        if update.changed || update.history != nil {
            if live?.id != update.live?.id {
                selected = live == nil || update.live != nil ? nil : live?.id
                if update.live != nil { endPreview(); showStats = false; showCounter = false }
            }
            live = update.live
            refresh?()
        }
    }
    private func followTurn() { advisor.follow(adviceOn ? live : nil) }
    /// Nobody can see an answer while the panels are hidden.
    private func followSettings() { advisor.isAutomatic = !adviceByClick && panelsOn }
    /// The player knows how a match ended that the log doesn't tell. Nil takes it back.
    func settle(_ match: Match, as outcome: MatchOutcome?) {
        queue.async {
            do {
                guard let db = self.reader?.db else { throw LocalError("战绩库尚未就绪") }
                try db.settle(match.id, as: outcome)
                let games = try db.recent(), ranked = try db.ranked()
                DispatchQueue.main.async {
                    self.trouble = nil
                    self.history = games
                    self.stats = Stats(ranked)
                    self.selected = match.id
                    self.refresh?()
                }
            } catch {
                let reason = error.localizedDescription
                DispatchQueue.main.async { self.trouble = reason }
            }
        }
    }
    /// One click instead of looking for Battle.net and the game in it.
    func startGame() {
        if let game = Self.game {
            NSApp.yieldActivation(to: game)
            game.activate()
            return
        }
        guard !starting else { return }
        guard let client = GameStart.client else { trouble = "没有找到战网，请先安装战网客户端"; return }
        trouble = nil
        starting = true
        let call = GameCall { quietly, done in GameStart.send(to: client, quietly: quietly, done: done) }
        self.call = call
        call.start(age: GameStart.age) { failure in
            self.starting = false
            switch failure {
            case .notOpened(let error): self.trouble = "战网没有打开：" + error.localizedDescription
            case .noGame: self.trouble = "炉石还没有启动。战网需要登录或更新时，处理完再点一次「启动炉石」"
            }
        }
    }
    func togglePreview() {
        if preview { endPreview() }
        else {
            preview = true
            locked = false
        }
        refresh?()
    }
    func endPreview() {
        if preview { preview = false; locked = true; refresh?() }
    }
    func configure(_ enable: Bool) {
        guard Self.game == nil else { message = "请先退出炉石传说，再修改长日志设置。"; return }
        do {
            if enable { try LogSettings().enable() } else { try LogSettings().undo() }
            extended = LogSettings().extended
            message = enable ? "长日志已开启，下次启动游戏生效。" : "已恢复游戏原有的日志上限。"
        } catch { message = error.localizedDescription }
    }
    func importDeck(_ text: String, completion: @escaping (String?) -> Void) {
        queue.async {
            do {
                guard let reader = self.reader else { throw LocalError("卡表尚未就绪") }
                let deck = try reader.catalog.decode(text)
                DispatchQueue.main.async { self.fallback = deck; self.refresh?(); completion(nil) }
            } catch {
                let reason = error.localizedDescription
                DispatchQueue.main.async { completion(reason) }
            }
        }
    }
}
