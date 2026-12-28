import AppKit
import SwiftUI

/// The opponent's code, the question under way, and every answer so far. Those stay on this Mac.
/// Main thread only.
final class CounterDesk: ObservableObject {
    enum Stage: Equatable { case idle, asking(since: Date, again: Bool), failed(String) }
    /// The pages behind 「历史记录」. The code and the question stay as they are meanwhile.
    enum Look: Equatable { case list, result(String) }

    @Published var text = "" { didSet { if text != oldValue { recognise() } } }
    @Published private(set) var foe: CounterFoe?
    @Published private(set) var note: String? // why the code can't be used
    @Published private(set) var stage = Stage.idle
    @Published private(set) var results: [CounterResult] = [] // the newest first
    @Published private(set) var broken = 0 // files that can't be read
    @Published var look: Look?
    /// The newest answer to the code in the field, which may have left Standard since.
    var own: CounterResult? {
        let code = foe?.deck.code ?? text.trimmingCharacters(in: .whitespacesAndNewlines)
        return results.first { $0.foe.deck.code == code }
    }
    /// The one opened from the history.
    var opened: CounterResult? {
        guard case .result(let id) = look else { return nil }
        return results.first { $0.id == id }
    }
    var plan: CounterPlan? { (opened ?? own)?.plan }
    /// Comes with the card table, and again when that is updated. Then a card can have
    /// changed or left Standard, and the older answers say so.
    var book: CardBook? {
        didSet {
            guard book != nil else { return }
            let wasAsking = isAsking
            cancel()
            if oldValue == nil { (records, unread) = store.load() }
            refresh()
            // Goes on where the player left off.
            if oldValue == nil, text.isEmpty, let last = results.first { text = last.foe.deck.code } else { recognise() }
            if wasAsking { stage = .failed("卡牌数据刚刚更新过，请重新分析。") }
        }
    }
    var ask: Asker = Codex.ask
    private var stop: (() -> Void)?
    private let store: CounterStore
    private var records: [String: CounterRecord] = [:] // by ID, as they are stored
    private var unread = 0
    private var unsaved: [String: String] = [:] // why, by ID
    init(store: CounterStore = CounterStore()) { self.store = store }

    var isAsking: Bool { if case .asking = stage { return true }; return false }
    /// For the sidebar, where somebody waits for the answer on another page.
    var summary: String {
        if isAsking { return "正在分析…" }
        return (opened ?? own)?.title ?? "配一套克制对手的牌"
    }

    private func refresh() {
        guard let book else { return }
        results = records.compactMap { $1.result($0, in: book) }.sorted { ($0.time, $0.id) > ($1.time, $1.id) }
        broken = unread + records.count - results.count
        for i in results.indices { if let reason = unsaved[results[i].id] { results[i].notes.insert(reason, at: 0) } }
        if look != nil && opened == nil { look = results.isEmpty ? nil : .list }
    }
    private func keep(_ record: CounterRecord) {
        let id = UUID().uuidString
        do { try store.save(record, as: id) }
        catch { unsaved[id] = "这次没能存到本机，退出应用后就看不到了。请检查磁盘空间。" }
        records[id] = record
        refresh()
    }

    private func recognise() {
        guard !isAsking else { return } // the question goes on with what it began with
        stage = .idle
        (foe, note) = (nil, nil)
        guard let book, text.contains(where: { !$0.isWhitespace }) else { return }
        do {
            foe = try book.recognise(text)
            // The game copies several lines, with the name of the deck.
            // A field that is being typed in only takes this a moment later.
            if let code = foe?.deck.code, text != code {
                let pasted = text
                DispatchQueue.main.async { [weak self] in if self?.text == pasted { self?.text = code } }
            }
        } catch { note = error.localizedDescription }
    }
    func begin() {
        guard let foe, let book, !isAsking else { return }
        send(book.question(against: foe), foe, book, since: Date(), again: false)
    }
    /// The same deck once more. The older answer stays in the history.
    func again(_ result: CounterResult) {
        guard !isAsking else { return }
        look = nil
        text = result.foe.deck.code
        begin()
    }
    func cancel() {
        stop?()
        stop = nil
        stage = .idle
    }
    private func send(_ question: Question, _ foe: CounterFoe, _ book: CardBook, since: Date, again: Bool) {
        stage = .asking(since: since, again: again)
        stop = ask(question) { [weak self] result in
            guard let self else { return }
            stop = nil
            switch result {
            case .failure(let failure): stage = .failed(failure.text)
            case .success(let data):
                do {
                    keep(CounterRecord(try book.read(data, against: foe), against: foe, time: Date(), book: book))
                    stage = .idle
                } catch {
                    // It gets one chance to put things right.
                    if let fault = error as? CounterFault, !again {
                        send(book.question(against: foe, after: data, fault), foe, book, since: since, again: true)
                    } else { stage = .failed("AI 两次给出的结果都不能用，这次没有配成。可以再试一次。") }
                }
            }
        }
    }
}

/// Opens the page from the sidebar of the main window.
struct CounterEntry: View {
    @ObservedObject var app: AppState
    @ObservedObject var desk: CounterDesk
    var body: some View {
        Button { app.showCounter.toggle() } label: {
            HStack(spacing:0) {
                VStack(alignment:.leading,spacing:5) {
                    Text("AI 克制").font(Ink.title(16)).foregroundStyle(Ink.gold)
                    Text(desk.summary).font(.system(size:11.5,weight:.medium)).foregroundStyle(app.showCounter ? Ink.gold : Ink.dim).lineLimit(1)
                }
                Spacer(minLength:4)
                Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold)).foregroundStyle(app.showCounter ? Ink.gold : Ink.dim)
            }.padding(.horizontal,21).padding(.vertical,12)
                .background(Ink.gold.opacity(app.showCounter ? 0.09 : 0))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint("贴上对手的套牌代码，让 AI 配一套克制它的牌")
    }
}

struct CounterPage: View {
    private enum Tab: String { case plan = "打法", ours = "新卡组", theirs = "对手套牌" }

    @ObservedObject var app: AppState
    @ObservedObject var desk: CounterDesk
    let narrow: Bool
    @State private var picked: Tab? // in a narrow window
    /// The opponent's cards come first there as well, until the question is asked.
    private var tab: Tab { picked ?? (shown == nil && desk.stage == .idle ? .theirs : .plan) }
    private var shown: CounterResult? { desk.opened ?? desk.own }
    private var foe: CounterFoe? { shown?.foe ?? desk.foe }
    @State private var theirs = false // in the column of a wide one
    @State private var copied = false

    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                VStack(alignment:.leading,spacing:6) {
                    Text(desk.look == .list ? "历史记录" : "AI 克制").font(Ink.title(narrow ? 17 : 21)).foregroundStyle(Ink.foil)
                    if desk.look == .list {
                        Text(desk.isAsking ? "正在分析，完成后会排在最上面" : "共 \(desk.results.count) 次，新的在上，点开看全部内容").font(.system(size:12)).foregroundStyle(Ink.dim)
                    } else if desk.opened == nil && (!narrow || desk.results.isEmpty && desk.foe == nil) {
                        Text("贴上对手的套牌代码，让 AI 配一套克制它的牌").font(.system(size:12)).foregroundStyle(Ink.dim)
                    }
                }
                Spacer()
                if desk.look == .list {
                    Button { desk.look = nil } label: { Label("返回分析",systemImage:"chevron.backward") }.buttonStyle(ToolButton()).fixedSize()
                } else if !desk.results.isEmpty {
                    Button { desk.look = .list } label: { Label("历史记录",systemImage:"clock.arrow.circlepath") }.buttonStyle(ToolButton()).fixedSize()
                        .help("以前每次分析的结果")
                }
                if app.current != nil && !(narrow && desk.look == .list) { // one way back is enough there
                    Button { app.showCounter = false } label: {
                        if narrow { Image(systemName:"chevron.backward") } else { Label("返回对局",systemImage:"chevron.backward") }
                    }.buttonStyle(ToolButton()).fixedSize().help("返回对局").accessibilityLabel("返回对局")
                }
            }
            if desk.look == .list { history.well() }
            else {
                if let opened = desk.opened { heading(opened) } else { entry }
                columns
            }
        }.padding(.horizontal,narrow ? 10 : 16).padding(.vertical,12).frame(maxWidth:.infinity,maxHeight:.infinity)
            .onChange(of:desk.opened?.id ?? desk.foe?.deck.code) { picked = nil; theirs = false; copied = false }
    }

    @ViewBuilder private var columns: some View {
        if narrow {
            if foe != nil {
                Picker("内容",selection:Binding(get:{ tab },set:{ picked = $0 })) {
                    ForEach(shown == nil ? [Tab.plan,.theirs] : [.plan,.ours,.theirs],id:\.self) { page in
                        Text(page == .plan && shown == nil ? "分析" : page.rawValue).tag(page)
                    }
                }.labelsHidden().pickerStyle(.segmented)
            }
            Group {
                if let foe, tab == .theirs { cards(of:foe) }
                else if let shown, tab == .ours { cards(of:shown.plan,shown.foe) }
                else { analysis }
            }.well()
        } else {
            GeometryReader { box in
                HStack(alignment:.top,spacing:14) {
                    analysis.well()
                    if let foe {
                        VStack(spacing:8) {
                            if let shown {
                                Picker("牌表",selection:$theirs) {
                                    Text(Tab.ours.rawValue).tag(false)
                                    Text(Tab.theirs.rawValue).tag(true)
                                }.labelsHidden().pickerStyle(.segmented)
                                if theirs { cards(of:foe) } else { cards(of:shown.plan,foe) }
                            } else { cards(of:foe) }
                        }.well().frame(width:min(310,max(226,box.size.width*0.38)))
                    }
                }
            }
        }
    }

    // MARK: The history

    private var history: some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:0) {
                ForEach(desk.results) { result in
                    Button { desk.look = .result(result.id) } label: {
                        VStack(alignment:.leading,spacing:7) {
                            let title = Text(result.title).font(Ink.title(15)).foregroundStyle(Ink.gold).fixedSize()
                            let date = Text(result.date).font(.system(size:12)).monospacedDigit().foregroundStyle(Ink.dim).fixedSize()
                            ViewThatFits(in:.horizontal) {
                                HStack(alignment:.firstTextBaseline,spacing:0) { title; Spacer(minLength:12); date }
                                VStack(alignment:.leading,spacing:4) { title; date }
                            }
                            Text(result.gist).font(.system(size:13)).lineSpacing(3).lineLimit(2).multilineTextAlignment(.leading)
                        }.padding(.horizontal,8).padding(.vertical,13).frame(maxWidth:.infinity,alignment:.leading)
                            .overlay(alignment:.bottom) { Rectangle().fill(Color.white.opacity(0.055)).frame(height:0.5) }
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("打开这次的完整内容")
                }
                if desk.broken > 0 {
                    Text("另有 \(desk.broken) 条读不出来。文件还在，没有删掉。").font(.system(size:12)).foregroundStyle(Ink.dim).padding(.horizontal,8).padding(.vertical,13)
                }
            }
        }
    }
    /// Takes the place of the field above an older answer.
    private func heading(_ result: CounterResult) -> some View {
        HStack(spacing:10) {
            VStack(alignment:.leading,spacing:5) {
                Text(result.title).font(Ink.title(15)).foregroundStyle(Ink.gold)
                Text(result.date + " 的分析").font(.system(size:12)).monospacedDigit().foregroundStyle(Ink.dim)
            }.fixedSize()
            Spacer(minLength:0)
            Button("重新分析") { desk.again(result) }.buttonStyle(ToolButton()).fixedSize().disabled(desk.isAsking).opacity(desk.isAsking ? 0.5 : 1)
                .help(desk.isAsking ? "正在分析，等这次完成" : "对手的这套牌再问一次 AI，会再用一次你的额度。这条记录会留着。")
        }
    }

    // MARK: The code

    private var entry: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:8) {
                TextField("对手的套牌代码",text:$desk.text,prompt:Text("粘贴对手的套牌代码").foregroundStyle(Ink.dim)).textFieldStyle(.plain).lineLimit(1)
                    .font(.system(size:12,design:.monospaced)).padding(.horizontal,10).frame(height:30)
                    .background(Ink.tile,in:Plate(4)).overlay(Plate(4).strokeBorder(Ink.gold.opacity(0.16),lineWidth:0.75))
                Button { desk.text = NSPasteboard.general.string(forType:.string) ?? "" } label: {
                    if narrow { Image(systemName:"doc.on.clipboard") } else { Label("粘贴",systemImage:"doc.on.clipboard") }
                }.buttonStyle(ToolButton()).fixedSize().help("粘贴刚才复制的套牌代码").accessibilityLabel("粘贴")
                Button(shown == nil ? "开始分析" : "重新分析") { desk.begin(); picked = nil }
                    .buttonStyle(ToolButton(strong:shown == nil)).fixedSize().disabled(desk.foe == nil).opacity(desk.foe == nil ? 0.5 : 1)
            }.disabled(desk.isAsking).opacity(desk.isAsking ? 0.5 : 1)
            let layout = narrow ? AnyLayout(VStackLayout(alignment:.leading,spacing:8)) : AnyLayout(HStackLayout(spacing:12))
            layout {
                if let note = desk.note {
                    Label(note,systemImage:"exclamationmark.triangle.fill").foregroundStyle(Ink.coral)
                } else if let foe = desk.foe {
                    Label("认出了：\(HeroClass.name(foe.heroClass) ?? "未知职业")，\(count(foe.deck)) 张牌",systemImage:"checkmark").foregroundStyle(Ink.aqua)
                }
                if !narrow { Spacer(minLength:0) }
                AgentButton(desk:app.ai,use:.counter)
            }.font(.system(size:12)).fixedSize(horizontal:false,vertical:true)
        }
    }
    private func count(_ deck: Deck) -> Int { deck.cards.values.reduce(0,+) }

    // MARK: The answer

    @ViewBuilder private var analysis: some View {
        if let opened = desk.opened {
            answer(opened)
        } else if case .asking(let since,let again) = desk.stage {
            message {
                ProgressView().controlSize(.small)
                Text(again ? "配出的牌不合规则，正在让 AI 重配" : "AI 正在想怎么克制\(HeroClass.name(desk.foe?.heroClass ?? "") ?? "对手")").font(Ink.title(17))
                TimelineView(.periodic(from:since,by:1)) { now in
                    Text("已等 \(max(0,Int(now.date.timeIntervalSince(since)))) 秒\(app.ai.wait(for:.counter).map { "，通常要 \(max(1,Int(($0/60).rounded()))) 分钟左右" } ?? "")。可以先去看别的页面。").monospacedDigit().foregroundStyle(Ink.dim)
                }
                Button("取消") { desk.cancel() }.buttonStyle(ToolButton()).padding(.top,4)
            }
        } else if let own = desk.own {
            answer(own)
        } else if case .failed(let reason) = desk.stage {
            message {
                Image(systemName:"exclamationmark.triangle").font(.system(size:28)).foregroundStyle(Ink.gold)
                Text(reason).fixedSize(horizontal:false,vertical:true)
                Button("再试一次") { desk.begin() }.buttonStyle(ToolButton(strong:true)).padding(.top,4)
            }
        } else {
            message {
                Image(systemName:"shield.lefthalf.filled").font(.system(size:32)).foregroundStyle(Ink.gold)
                Text(desk.foe == nil ? "想克制哪套牌？" : "认对了就点「开始分析」").font(Ink.title(20))
                Text(desk.foe == nil ? "复制那套牌的代码，贴到上面。代码以 AAE 开头，可以在游戏的「我的收藏」或套牌网站上复制。" :
                        "AI 会挑一个职业，配出 30 张牌，并讲清楚起手留什么、每个回合怎么打、要防什么。")
                    .foregroundStyle(Ink.dim).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
    private func message<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        VStack(spacing:12,content:content).font(.system(size:13)).multilineTextAlignment(.center)
            .frame(maxWidth:360).padding(.horizontal,12).frame(maxWidth:.infinity,maxHeight:.infinity)
    }

    private func answer(_ result: CounterResult) -> some View {
        let plan = result.plan, matches = Matches(plan,result.foe)
        return ScrollView {
            VStack(alignment:.leading,spacing:18) {
                VStack(alignment:.leading,spacing:9) {
                    ForEach(notes(result),id:\.self) {
                        Label($0,systemImage:"info.circle").font(.system(size:12)).foregroundStyle(Ink.gold).fixedSize(horizontal:false,vertical:true)
                    }
                    Text("推荐：" + (HeroClass.name(plan.heroClass) ?? "")).font(Ink.title(20)).foregroundStyle(Ink.foil)
                    HStack(spacing:10) {
                        Kicker(text:"AI 推测，不是实战胜率",color:Ink.gold)
                        if desk.opened == nil { Text(result.date).font(.system(size:12)).monospacedDigit().foregroundStyle(Ink.dim) }
                    }.lineLimit(1)
                }
                section("为什么克制") { CardProse(plan.why,matches) }
                section("核心打法") { CardProse(plan.core,matches) }
                section("起手留牌") { ForEach(plan.keep.indices,id:\.self) { tip(plan.keep[$0],result,matches,mine:true) } }
                section("各回合怎么打") {
                    ForEach(plan.turns.indices,id:\.self) { i in
                        VStack(alignment:.leading,spacing:5) {
                            Text(plan.turns[i].when).font(.system(size:13,weight:.semibold)).foregroundStyle(Ink.aqua)
                            CardProse(plan.turns[i].text,matches)
                        }.padding(.bottom,4)
                    }
                }
                section("要防的牌") { ForEach(plan.watch.indices,id:\.self) { tip(plan.watch[$0],result,matches,mine:false) } }
                section("这套牌的弱点") { CardProse(plan.weakness,matches) }
            }.padding(.horizontal,6).padding(.top,2).padding(.bottom,14).frame(maxWidth:.infinity,alignment:.leading)
        }.id(result.id)
    }
    private func notes(_ result: CounterResult) -> [String] {
        guard desk.opened == nil, case .failed(let reason) = desk.stage else { return result.notes }
        return ["没有得到新的结果，下面是上一次的。" + reason] + result.notes
    }
    private func section<V: View>(_ title: String, @ViewBuilder _ content: () -> V) -> some View {
        VStack(alignment:.leading,spacing:9) {
            HStack(spacing:10) {
                Text(title).font(Ink.title(15)).foregroundStyle(Ink.gold).fixedSize()
                BrassRule()
            }
            content()
        }
    }
    /// The card with what is printed on it, and what the AI says about it.
    private func tip(_ tip: CounterPlan.Tip, _ result: CounterResult, _ matches: Matches, mine: Bool) -> some View {
        VStack(alignment:.leading,spacing:4) {
            MatchCard(match:mine ? matches.ours : matches.theirs,card:tip.card,mine:mine).frame(height:36)
            if let text = tip.card.info?.text ?? result.lost[tip.card], !text.isEmpty {
                Text("效果：" + Related.oneLine(text)).font(.system(size:11.5)).foregroundStyle(Ink.dim).fixedSize(horizontal:false,vertical:true)
            }
            CardProse(tip.text,matches)
        }.padding(.bottom,5)
    }

    // MARK: The cards

    private func cards(of foe: CounterFoe) -> some View {
        VStack(spacing:0) {
            title("对手套牌",(HeroClass.name(foe.heroClass) ?? "未知职业") + " · \(count(foe.deck)) 张")
            BrassRule().padding(.top,9)
            list(foe.deck,Matches(nil,foe).theirs,mine:false)
        }
    }
    private func cards(of plan: CounterPlan, _ foe: CounterFoe) -> some View {
        VStack(spacing:0) {
            title("新卡组",(HeroClass.name(plan.heroClass) ?? "") + " · \(count(plan.deck)) 张")
            HStack {
                Text("约 \(plan.dust) 尘").monospacedDigit().help("按全部合成计算，核心系列不用合成。应用不知道你已经有哪些牌。")
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(plan.deck.code,forType:.string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline:.now()+2) { copied = false }
                } label: { Label(copied ? "已复制" : "复制代码",systemImage:copied ? "checkmark" : "doc.on.doc") }
                    .buttonStyle(ToolButton(strong:true)).fixedSize().help("复制后打开炉石的「我的收藏」，新建套牌时会自动识别")
            }.font(.system(size:12)).foregroundStyle(Ink.dim).lineLimit(1).frame(height:42)
            BrassRule()
            list(plan.deck,Matches(plan,foe).ours,mine:true)
        }
    }
    private func title(_ text: String, _ detail: String) -> some View {
        HStack {
            Label(text,systemImage:"square.stack.3d.up.fill").font(Ink.title(15)).foregroundStyle(Ink.gold)
            Spacer()
            Text(detail).font(.system(size:12)).foregroundStyle(Ink.dim)
        }.lineLimit(1)
    }
    private func list(_ deck: Deck, _ match: Match, mine: Bool) -> some View {
        let cards = Array(deck.cards).sorted(by:cardOrder)
        return ScrollView {
            LazyVStack(spacing:0) {
                ForEach(cards.indices,id:\.self) { i in MatchCard(match:match,card:cards[i].0,count:cards[i].1,mine:mine).deckRow() }
            }.padding(.vertical,5)
        }.id(deck.code)
    }
}

/// Hovering a card needs a match, for what the card can lead to in it.
struct Matches {
    let ours: Match, theirs: Match
    let owned: Set<Card>
    init(_ plan: CounterPlan?, _ foe: CounterFoe) {
        var data = MatchSnapshot()
        data.opponentClass = foe.heroClass
        theirs = Match(id:"counter-theirs",time:.distantPast,deck:nil,data:data)
        data.ownClass = plan?.heroClass
        data.remaining = plan?.deck.cards ?? [:]
        ours = Match(id:"counter-ours",time:.distantPast,deck:plan?.deck,data:data)
        owned = Set(data.remaining.keys)
    }
}

/// Text in which every card can be hovered like a row of a list.
struct CardProse: NSViewRepresentable {
    let prose: [Prose]
    let matches: Matches
    @Environment(\.cardHover) private var hover
    @AppStorage("disableHover") private var plain = false
    init(_ prose: [Prose], _ matches: Matches) { (self.prose,self.matches) = (prose,matches) }

    func makeNSView(context: Context) -> ProseView { ProseView() }
    func updateNSView(_ view: ProseView, context: Context) { view.show(prose,matches,hover:hover,tips:plain) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ProseView, context: Context) -> CGSize? {
        let width = min(2000,max(40,proposal.width ?? 320))
        return CGSize(width:width,height:nsView.height(width))
    }
}

/// A card opens beside the list around its row. For a name within a text, this makes the
/// name itself that list. Otherwise the card would open beside the whole column, far from the word.
private final class WordFrame: NSScrollView {
    let spot = CardSpot()
    override init(frame: NSRect) {
        super.init(frame:frame)
        drawsBackground = false
        contentView.drawsBackground = false
        documentView = spot
        setAccessibilityHidden(true) // the text around it is read instead
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class ProseView: NSView {
    private let storage = NSTextStorage(), manager = NSLayoutManager(), box = NSTextContainer()
    private var shown: [Prose] = []
    private var names: [(range: NSRange, card: Card)] = []
    private var words: [WordFrame] = []
    var spots: [CardSpot] { words.map(\.spot) }
    private var matches: Matches?
    private weak var hover: CardHover?
    private var tips = false
    private static let font = NSFont.systemFont(ofSize:13)
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame:frame)
        box.lineFragmentPadding = 0
        manager.addTextContainer(box)
        storage.addLayoutManager(manager)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }
    required init?(coder: NSCoder) { nil }

    func show(_ prose: [Prose], _ matches: Matches, hover: CardHover?, tips: Bool) {
        (self.matches,self.hover,self.tips) = (matches,hover,tips)
        if prose != shown {
            shown = prose
            names = []
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 4
            let text = NSMutableAttributedString()
            for part in prose {
                switch part {
                case .text(let words): text.append(NSAttributedString(string:words,attributes:[.font:Self.font,.foregroundColor:NSColor(Ink.text)]))
                case .card(let card):
                    names.append((NSRange(location:text.length,length:(card.name as NSString).length),card))
                    text.append(NSAttributedString(string:card.name,attributes:[.font:NSFont.systemFont(ofSize:13,weight:.semibold),.foregroundColor:NSColor(Ink.gold)]))
                }
            }
            text.addAttribute(.paragraphStyle,value:style,range:NSRange(location:0,length:text.length))
            storage.setAttributedString(text)
            setAccessibilityValue(text.string)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
        needsLayout = true
    }
    func height(_ width: CGFloat) -> CGFloat {
        box.size = CGSize(width:width,height:.greatestFiniteMagnitude)
        manager.ensureLayout(for:box)
        return ceil(manager.usedRect(for:box).height)
    }
    /// A name that goes on in the next line has two places.
    override func layout() {
        super.layout()
        _ = height(bounds.width)
        var places: [(CGRect, Card)] = []
        for (range, card) in names {
            let glyphs = manager.glyphRange(forCharacterRange:range,actualCharacterRange:nil)
            manager.enumerateEnclosingRects(forGlyphRange:glyphs,withinSelectedGlyphRange:NSRange(location:NSNotFound,length:0),in:box) { rect, _ in
                places.append((CGRect(x:rect.minX-2,y:rect.minY-1,width:rect.width+4,height:min(rect.height,18)+1).integral,card))
            }
        }
        while words.count > places.count { words.removeLast().removeFromSuperview() }
        while words.count < places.count {
            words.append(WordFrame())
            addSubview(words.last!)
        }
        removeAllToolTips()
        for (word, (rect, card)) in zip(words,places) {
            if word.frame != rect { word.frame = rect; word.spot.frame = CGRect(origin:.zero,size:rect.size) }
            let mine = matches?.owned.contains(card) == true, spot = word.spot
            (spot.hover,spot.card,spot.mine,spot.match) = (hover,card,mine,mine ? matches?.ours : matches?.theirs)
            if tips { addToolTip(rect,owner:card.helpText as NSString,userData:nil) }
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        _ = height(bounds.width) // whoever measured last may have asked for another width
        manager.drawGlyphs(forGlyphRange:manager.glyphRange(for:box),at:.zero)
    }
}
