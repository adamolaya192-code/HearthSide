import SwiftUI

private let detailClock: DateFormatter = {
    let clock = DateFormatter()
    clock.locale = Locale(identifier: "en_US_POSIX")
    clock.dateFormat = "M月d日 HH:mm"
    return clock
}()

private enum Sheet: Int, Identifiable {
    case settings, manual
    var id: Int { rawValue }
}

private struct ListHeight: EnvironmentKey { static let defaultValue: CGFloat = 41 }
extension EnvironmentValues {
    var listHeight: CGFloat {
        get { self[ListHeight.self] }
        set { self[ListHeight.self] = newValue }
    }
}

struct Dashboard: View {
    @ObservedObject var app: AppState
    var hover: CardHover? = nil
    @State private var sheet: Sheet?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let rail = w >= 800
            let narrow = w < 580
            let row = min(50, max(33,round(geo.size.height / 18)))
            VStack(spacing:0) {
                Masthead(app:app,rail:rail,narrow:narrow,tight:w < 420) { sheet = .settings }
                BrassRule()
                HStack(spacing:0) {
                    if rail {
                        HistoryRail(app:app).frame(width:min(238,max(194,w*0.218)))
                        Rectangle().fill(Ink.stroke).frame(width:1)
                    }
                    if app.showCounter {
                        CounterPage(app:app,desk:app.counter,narrow:narrow).environment(\.listHeight,row)
                    } else if app.showStats {
                        StatsPage(app:app,narrow:narrow)
                    } else if let match = app.current {
                        Details(match:match,narrow:narrow) { app.settle(match,as:$0) }.id(match.id)
                            .environment(\.listHeight,row)
                    } else {
                        VStack(spacing:12) {
                            if app.busy { ProgressView().controlSize(.small) }
                            else {
                                Image(systemName:"rectangle.stack.badge.play").font(.system(size:32)).foregroundStyle(Ink.gold)
                                Text("准备好开始第一局").font(Ink.title(20))
                                Text("进入标准对局后，浮窗会自动出现。").foregroundStyle(Ink.dim)
                                GameButton(app:app).padding(.top,4)
                            }
                        }.frame(maxWidth:.infinity,maxHeight:.infinity)
                    }
                }
                BrassRule()
                HStack(spacing:10) {
                    if let warning = app.notice {
                        Label(warning,systemImage:"exclamationmark.triangle.fill").foregroundStyle(Ink.gold)
                            .lineLimit(2).help(warning)
                    } else if app.preview {
                        Text(narrow ? "浮窗预览" : "拖动浮窗调整位置，结束预览后自动锁定。")
                            .foregroundStyle(Ink.dim).lineLimit(2)
                    } else if let deck = app.fallback {
                        Text("备用套牌 · " + deck.name).foregroundStyle(Ink.gold).lineLimit(1)
                    } else if rail {
                        HStack(spacing:13) {
                            Label("⌃⌥H  显隐",systemImage:"eye")
                            Label(app.locked ? "⌃⌥L  解锁" : "⌃⌥L  锁定",systemImage:app.locked ? "lock" : "lock.open")
                        }.foregroundStyle(Ink.dim)
                    }
                    Spacer(minLength:1)
                    if app.notice == nil && !app.preview && app.fallback == nil && !narrow {
                        RarityGuide()
                        Spacer(minLength:1)
                    }
                    Button { sheet = .manual } label: {
                        Label(app.fallback == nil ? "导入套牌" : "备用套牌",systemImage:"doc.on.clipboard")
                    }.buttonStyle(ToolButton()).fixedSize()
                    Button { app.togglePreview() } label: {
                        Label(app.preview ? "结束预览" : "预览浮窗",systemImage:app.preview ? "checkmark" : "macwindow.on.rectangle")
                    }.buttonStyle(ToolButton(strong:true)).disabled(!app.preview && app.previewMatch == nil).fixedSize()
                }.font(.system(size:12)).padding(.horizontal,narrow ? 10 : 18).frame(height:50).background(Ink.rail)
            }.foregroundStyle(Ink.text).background(Ink.bg).tint(Ink.gold)
        }
        .environment(\.cardHover,hover)
        .frame(minWidth:360,minHeight:360)
        .sheet(item:$sheet) { page in
            if page == .settings { Preferences(app:app) }
            else { ImportDeck(app:app) }
        }.preferredColorScheme(.dark)
    }
}

private struct Masthead: View {
    @ObservedObject var app: AppState
    let rail: Bool
    let narrow: Bool
    let tight: Bool // no room for the name of the app
    let settings: () -> Void
    var body: some View {
        HStack(spacing:narrow ? 6 : 12) {
            if !narrow { Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:38,height:38) }
            if !tight { Text("炉边记牌").font(Ink.title(narrow ? 16 : 20)).tracking(1).foregroundStyle(Ink.foil).fixedSize() }
            if !rail {
                Menu(app.showCounter ? "AI 克制" : app.showStats ? "战绩统计" : "最近对局") {
                    Button("战绩统计") { app.showStats = true }
                    Button("AI 克制") { app.showCounter = true }
                    Divider()
                    if let live = app.live {
                        Button("当前对局 · " + live.title) { app.selected = nil; app.showStats = false; app.showCounter = false; app.refresh?() }
                    }
                    ForEach(app.history) { match in
                        Button(detailClock.string(from:match.time) + " · " + match.data.opponent + " · " + match.data.outcome.label) {
                            app.selected = match.id
                            app.showStats = false
                            app.showCounter = false
                            app.refresh?()
                        }
                    }
                }.fixedSize()
            }
            Spacer(minLength:0)
            if !narrow {
                HStack(spacing:6) {
                    Circle().fill(app.notice != nil ? Ink.gold : Ink.aqua).frame(width:6,height:6)
                    Text(app.status).font(.system(size:11,weight:.medium))
                }.foregroundStyle(Ink.dim)
                Rectangle().fill(Ink.stroke).frame(width:1,height:14)
            }
            GameButton(app:app,compact:narrow)
            Toggle("自动浮窗",isOn:$app.panelsOn).toggleStyle(.switch).controlSize(.small)
                .font(.system(size:12,weight:.medium)).tint(Ink.bronze).fixedSize()
            Button(action:settings) {
                Image(systemName:"gearshape").font(.system(size:16)).foregroundStyle(Ink.gold)
                    .frame(width:28,height:28)
            }.buttonStyle(.plain).help("设置浮窗和长日志")
        }.padding(.horizontal,narrow ? 10 : 18).frame(height:narrow ? 46 : 58)
            .background { if rail { EmpireArt().frame(width:168,height:56) } }
            .background(Ink.rail)
    }
}

private struct HistoryRail: View {
    @ObservedObject var app: AppState
    private var currentID: String? { app.current?.id }
    private func row(_ match: Match) -> some View {
        let selected = !app.showStats && !app.showCounter && currentID == match.id
        return Button {
            app.selected = match.data.outcome == .playing ? nil : match.id
            app.showStats = false
            app.showCounter = false
            app.refresh?()
        } label: {
            HStack(spacing: 10) {
                Rectangle().fill(match.data.outcome.color).frame(width:6,height:6)
                    .rotationEffect(.degrees(45))
                    .shadow(color:match.data.outcome.color.opacity(0.3),radius:4)
                VStack(alignment: .leading, spacing: 4) {
                    Text("对阵 " + match.data.opponent).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(match.time.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Locale(identifier: "zh_CN"))))
                        .font(.system(size: 11, design: .rounded)).monospacedDigit().foregroundStyle(Ink.dim)
                }
                Spacer(minLength: 0)
                Text(match.data.outcome.label).font(.system(size: 12, weight: .semibold)).foregroundStyle(match.data.outcome.color)
            }.padding(.horizontal, 12).frame(height: 54)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius:7).fill(Ink.gold.opacity(0.09))
                    } else {
                        Rectangle().fill(Color.white.opacity(0.055)).frame(height:0.5).padding(.horizontal,8)
                            .frame(maxHeight:.infinity,alignment:.bottom)
                    }
                }
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    var body: some View {
        let total = app.stats.total
        VStack(alignment: .leading, spacing: 0) {
            Button { app.showStats.toggle() } label: { VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("标准天梯").font(Ink.title(16)).foregroundStyle(Ink.gold)
                    Spacer()
                    Text("有效 \(total.games) 局").font(.system(size: 11)).foregroundStyle(Ink.dim)
                }
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(total.percent)
                        .font(Ink.number(27)).foregroundStyle(Ink.foil).monospacedDigit()
                    Text("胜率").font(.system(size: 11)).foregroundStyle(Ink.dim)
                    Spacer()
                    Text("\(total.wins) 胜").foregroundStyle(Ink.aqua)
                    Text("\(total.losses) 负").foregroundStyle(Ink.coral)
                }.font(.system(size: 12, weight: .medium))
                WinBar(tally: total).frame(height: 4)
                HStack {
                    Text("按套牌和对手职业查看")
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                }.font(.system(size: 11.5, weight: .medium)).foregroundStyle(app.showStats ? Ink.gold : Ink.dim)
            }.padding(.horizontal, 21).padding(.top, 20).padding(.bottom, 14)
                .background(Ink.gold.opacity(app.showStats ? 0.09 : 0))
                .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("打开战绩统计")
            BrassRule().padding(.horizontal, 21)
            CounterEntry(app: app, desk: app.counter).padding(.bottom, 12)
            HStack(spacing:10) {
                Text("最近对局").font(Ink.title(14)).foregroundStyle(Ink.gold)
                BrassRule()
            }.padding(.horizontal,21).padding(.bottom,8)
            ScrollView {
                LazyVStack(spacing: 3) {
                    if let live = app.live { row(live) }
                    ForEach(app.history) { match in row(match) }
                }.padding(.horizontal, 10).padding(.bottom, 12)
            }
            if app.history.contains(where: { !$0.isComplete }) {
                Text("未记完的不计入胜率，点开可补记结果").font(.system(size: 11)).foregroundStyle(Ink.dim).padding(.horizontal, 21).padding(.vertical, 12)
            }
        }.background(LinearGradient(colors:[Ink.tile,Ink.rail,Ink.bg],startPoint:.top,endPoint:.bottom))
    }
}

private struct Details: View {
    let match: Match
    let narrow: Bool
    let settle: (MatchOutcome?) -> Void
    @State private var enemy = false
    private var data: MatchSnapshot { match.data }
    private var ongoing: Bool { data.outcome == .playing }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 9) {
                        Text(match.title).font(Ink.title(narrow ? 17 : 21)).foregroundStyle(Ink.foil).lineLimit(1)
                        Kicker(text: data.outcome.label, color: data.outcome.color)
                    }
                    HStack(spacing: 7) {
                        Text(ongoing ? "实时对局" : (match.isCut ? "中断时记录" : "终局记录"))
                        Text("·")
                        Text(detailClock.string(from: match.time))
                        Text("·")
                        Text("第 \(data.turn) 回合")
                    }.font(.system(size: 12)).foregroundStyle(Ink.dim)
                }
                Spacer()
                if let deck = match.deck {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(deck.code, forType: .string)
                    } label: {
                        if narrow { Image(systemName:"doc.on.doc") } else { Label("复制代码", systemImage: "doc.on.doc") }
                    }.buttonStyle(ToolButton()).help("复制这局使用的套牌代码")
                }
            }
            if match.isCut { cutNote }
            else if let warning = data.warning {
                Label(warning, systemImage: "info.circle").font(.system(size: 12)).foregroundStyle(Ink.gold)
            }
            if let n = match.deck?.unlisted, n > 0 {
                Label("有 \(n) 张新卡还没有收录，可在设置中更新卡牌数据", systemImage: "arrow.down.circle")
                    .font(.system(size: 12)).foregroundStyle(Ink.gold)
            }
            if narrow {
                Picker("牌表",selection:$enemy) {
                    Text("我的牌库").tag(false)
                    Text("对手出牌").tag(true)
                }.labelsHidden().pickerStyle(.segmented)
            }
            HStack(alignment:.top,spacing:14) {
                if !narrow || !enemy { DeckColumn(match:match).well() }
                if !narrow || enemy { opponent.well() }
            }
        }.padding(.horizontal,narrow ? 10 : 16).padding(.vertical,12).frame(maxWidth:.infinity,maxHeight:.infinity)
    }

    /// Why there is no result, and a way to add it.
    private var cutNote: some View {
        let full = data.warning?.contains("上限") == true || data.warning?.contains("截断") == true
        let reason = match.byHand == true ? "日志没有记完这局，结果是你补记的。" :
            full ? "炉石的日志写满 10 MB 就不再记录，所以没有读到这局的输赢。" : "对局中途退出了炉石，或掉线后没有回来，所以没有读到这局的输赢。"
        return HStack(spacing: 8) {
            Label(reason, systemImage: "info.circle").font(.system(size: 12)).foregroundStyle(Ink.gold)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if match.byHand == true {
                Button("撤销") { settle(nil) }.buttonStyle(ToolButton()).help("恢复为未记完")
            } else {
                Button("记为落败") { settle(.lost) }.buttonStyle(ToolButton()).help("投降也算落败")
                Button("记为胜利") { settle(.won) }.buttonStyle(ToolButton())
            }
        }.fixedSize(horizontal: false, vertical: true)
    }

    private var opponent: some View {
        VStack(spacing:0) {
            HStack {
                Label("对手出牌", systemImage: "shield.lefthalf.filled").font(Ink.title(15)).foregroundStyle(Ink.gold)
                Spacer()
                Text(data.opponent).font(.system(size: 12)).foregroundStyle(Ink.dim)
            }.font(.system(size: 14, weight: .semibold))
            HStack {
                Text("牌库  \(data.theirDeckCount) 张")
                Spacer()
                Text("手牌  \(data.theirHandCount)")
            }.font(.system(size: 12)).foregroundStyle(Ink.dim).frame(height: 40)
            BrassRule()
            let plays = Array(data.plays.reversed())
            ScrollView {
                LazyVStack(spacing: 0) {
                    if plays.isEmpty { Text("暂无公开出牌").foregroundStyle(Ink.dim).padding(.vertical, 30) }
                    ForEach(plays.indices, id: \.self) { i in
                        MatchCard(match: match, card: plays[i].card, turn: plays[i].turn, created: plays[i].created == true, mine: false).deckRow()
                    }
                }.padding(.vertical, 5)
            }
        }
    }
}

private struct DeckColumn: View {
    private enum Page: String, CaseIterable {
        case remaining = "余牌", original = "原套牌", draws = "抽牌记录"
    }

    let match: Match
    @State private var page = Page.remaining
    private var data: MatchSnapshot { match.data }
    private var summary: String {
        switch page {
        case .remaining: return "剩余 \(data.myDeckCount) 张"
        case .original: return "共 \(match.deck?.cards.values.reduce(0, +) ?? 0) 张"
        case .draws:
            guard let draws = data.trackedDraws else { return "" }
            return match.isCut ? "已记 \(draws.count) 张" : "已抽 \(draws.count) 张"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Label("我的牌库", systemImage: "square.stack.3d.up.fill")
                    .font(Ink.title(15)).foregroundStyle(Ink.gold)
                Spacer(minLength: 0)
                Text(summary)
                Text("手牌 \(data.myHandCount)")
            }.font(.system(size: 12)).foregroundStyle(Ink.dim).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            Picker("我的牌库", selection: $page) {
                ForEach(Page.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode).disabled(mode == .original && match.deck == nil)
                }
            }.pickerStyle(.segmented).labelsHidden().frame(height: 40)
            BrassRule()
            ScrollView {
                LazyVStack(spacing: 0) {
                    if page == .draws { drawRows }
                    else { deckRows }
                }.padding(.vertical, 5)
            }.id(page)
        }
    }

    /// Related cards of the original deck are found in all of it, not in what was left at the end.
    private var unplayed: Match {
        var start = match
        start.data.remaining = match.deck?.cards ?? [:]
        start.data.ownPlays = nil
        return start
    }

    @ViewBuilder private var deckRows: some View {
        let original = page == .original
        let cards = original ? Array(match.deck?.cards ?? [:]).sorted(by: cardOrder) : data.sortedRemaining
        if !original && data.unknown > 0 {
            Text("另有 \(data.unknown) 张未知卡牌").foregroundStyle(Ink.gold).padding(7)
        }
        if cards.isEmpty && (original || data.unknown == 0) {
            Text(match.deck == nil ? "未识别到套牌" : "牌库已空").foregroundStyle(Ink.dim).padding(.vertical, 30)
        }
        let source = original ? unplayed : match
        ForEach(cards.indices, id: \.self) { i in
            MatchCard(match: source, card: cards[i].0, count: cards[i].1).deckRow()
        }
    }

    @ViewBuilder private var drawRows: some View {
        if let draws = data.trackedDraws {
            if draws.isEmpty {
                let message = match.isCut ? "中断前未记录到抽牌" :
                    (data.outcome == .playing ? "尚未抽牌" : "本局没有抽牌")
                Text(message).foregroundStyle(Ink.dim).padding(.vertical, 18)
            } else if match.isCut {
                Text("仅显示中断前的抽牌").font(.system(size: 11)).foregroundStyle(Ink.gold).padding(.vertical, 5)
            }
            // A shuffled card can be drawn more than once with the same entity ID.
            ForEach(draws.indices.reversed(), id: \.self) { i in
                MatchCard(match: match, card: draws[i].card, turn: draws[i].turn).deckRow()
            }
        } else {
            Text("旧版对局未保存抽牌明细").foregroundStyle(Ink.dim).padding(.vertical, 30)
        }
        if let opening = data.opening, !opening.isEmpty {
            BrassRule().padding(.vertical, 5)
            ForEach(opening.indices, id: \.self) { i in
                HStack(spacing: 7) {
                    Text("起手").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.aqua).frame(width: 25)
                    MatchCard(match: match, card: opening[i])
                }.deckRow()
            }
        }
    }
}

/// A card of a match. Hovering it opens the same panels as in a sidebar.
struct MatchCard: View {
    let match: Match
    let card: Card
    var count: Int? = nil
    var turn: Int? = nil
    var created = false
    var mine = true
    @Environment(\.cardHover) private var hover
    @AppStorage("disableHover") private var plain = false
    var body: some View {
        CardLine(card:card,count:count,turn:turn,created:created,showHelp:plain)
            .overlay(HoverSpot(hover:hover,match:match,card:card,created:created,mine:mine))
            .accessibilityHint(plain ? "" : card.helpText)
    }
}

private struct DeckRow: ViewModifier {
    @Environment(\.listHeight) var height
    func body(content:Content) -> some View {
        content.frame(height:height)
    }
}

extension View {
    func deckRow() -> some View { modifier(DeckRow()) }
}
