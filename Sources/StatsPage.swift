import SwiftUI

struct StatsPage: View {
    @ObservedObject var app: AppState
    let narrow: Bool
    @State private var picked: Stats.DeckID?
    @State private var opponents = false
    private var stats: Stats { app.stats }
    /// The chosen deck disappears if its name changes in the stored matches.
    private var deck: Stats.DeckRow? { stats.decks.first { $0.id == picked } }

    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                VStack(alignment:.leading,spacing:6) {
                    Text("战绩统计").font(Ink.title(narrow ? 17 : 21)).foregroundStyle(Ink.foil)
                    Text(summary).font(.system(size:12)).foregroundStyle(Ink.dim)
                }
                Spacer()
                if app.current != nil {
                    Button { app.showStats = false } label: {
                        if narrow { Image(systemName:"chevron.backward") } else { Label("返回对局",systemImage:"chevron.backward") }
                    }.buttonStyle(ToolButton()).help("返回对局")
                }
            }
            if stats.total.games == 0 {
                Text("打完一局标准天梯后，这里会显示胜率。").foregroundStyle(Ink.dim)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                if narrow {
                    Picker("统计方式",selection:$opponents) {
                        Text("按套牌").tag(false)
                        Text("按对手职业").tag(true)
                    }.labelsHidden().pickerStyle(.segmented)
                }
                HStack(alignment:.top,spacing:14) {
                    if !narrow || !opponents { deckList.well() }
                    if !narrow || opponents { classList.well() }
                }
            }
        }.padding(.horizontal,narrow ? 10 : 16).padding(.vertical,12).frame(maxWidth:.infinity,maxHeight:.infinity)
    }

    private var summary: String {
        var text = "标准天梯  ·  \(stats.total.games) 局有结果"
        if stats.unfinished > 0 { text += "  ·  另有 \(stats.unfinished) 局未记完，不计入" }
        return text
    }
    private func heading(_ title: String, _ icon: String, _ detail: String) -> some View {
        VStack(spacing:10) {
            HStack {
                Label(title,systemImage:icon).font(Ink.title(15)).foregroundStyle(Ink.gold).fixedSize()
                Spacer()
                Text(detail).font(.system(size:12)).foregroundStyle(Ink.dim).lineLimit(1)
            }
            BrassRule()
        }
    }

    private var deckList: some View {
        VStack(spacing:0) {
            heading("按套牌","square.stack.3d.up.fill","\(stats.decks.count) 套")
            ScrollView {
                LazyVStack(spacing:3) {
                    deckButton(nil,title:"全部套牌",detail:"所有标准天梯对局",tally:stats.total)
                    ForEach(stats.decks) { row in
                        deckButton(row.id,title:row.id == .unknown ? "未识别套牌" : row.id.name,detail:describe(row),tally:row.tally)
                    }
                }.padding(.vertical,7)
            }
        }
    }
    private func describe(_ row: Stats.DeckRow) -> String {
        let day = row.last.formatted(.dateTime.month(.defaultDigits).day().locale(Locale(identifier:"zh_CN")))
        return [HeroClass.name(row.id.heroClass),"最近 " + day,row.versions.count > 1 ? "\(row.versions.count) 个版本" : nil]
            .compactMap { $0 }.joined(separator:"  ·  ")
    }
    private func deckButton(_ id: Stats.DeckID?, title: String, detail: String, tally: Tally) -> some View {
        let selected = deck?.id == id
        return Button {
            picked = id
            if narrow { opponents = true }
        } label: {
            HStack(spacing:10) {
                VStack(alignment:.leading,spacing:5) {
                    Text(title).font(.system(size:13.5,weight:.semibold)).lineLimit(1)
                    Text(detail).font(.system(size:11)).foregroundStyle(Ink.dim).lineLimit(1)
                }
                Spacer(minLength:0)
                VStack(alignment:.trailing,spacing:5) {
                    Rate(tally:tally,size:17)
                    Record(tally:tally)
                }.fixedSize()
            }.padding(.horizontal,11).frame(height:58)
                .background(RoundedRectangle(cornerRadius:7).fill(selected ? Ink.gold.opacity(0.11) : .white.opacity(0.025)))
                .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(Ink.gold.opacity(selected ? 0.38 : 0),lineWidth:0.8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            .help(row(id).map { $0.versions.count > 1 ? "同名同职业的套牌合并计算，换过牌的算作不同版本" : "" } ?? "")
    }
    private func row(_ id: Stats.DeckID?) -> Stats.DeckRow? { stats.decks.first { $0.id == id } }

    private var classList: some View {
        let rows = stats.classes(deck?.id)
        return VStack(spacing:0) {
            heading("按对手职业","shield.lefthalf.filled",deck.map { $0.id == .unknown ? "未识别套牌" : $0.id.name } ?? "全部套牌")
            ScrollView {
                VStack(spacing:0) {
                    // Shared columns keep every bar the same length, so they can be compared.
                    Grid(horizontalSpacing:12,verticalSpacing:0) {
                        ForEach(rows) { row in
                            GridRow {
                                Text(HeroClass.name(row.id) ?? "未知职业").font(.system(size:13,weight:.medium)).fixedSize()
                                    .gridColumnAlignment(.leading)
                                WinBar(tally:row.tally).frame(height:5)
                                Record(tally:row.tally).fixedSize().gridColumnAlignment(.trailing)
                                Rate(tally:row.tally,size:15).fixedSize().gridColumnAlignment(.trailing)
                            }.frame(height:40)
                            Rectangle().fill(.white.opacity(0.055)).frame(height:0.5)
                        }
                    }.padding(.horizontal,6)
                    if rows.contains(where:\.tally.isSmall) {
                        Text("不足 5 局的胜率仅供参考，用灰色显示").font(.system(size:11)).foregroundStyle(Ink.dim)
                            .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,6).padding(.vertical,11)
                    }
                }.padding(.vertical,5)
            }
        }
    }
}

/// Wins against everything else. Ties count as played but not won.
struct WinBar: View {
    let tally: Tally
    var body: some View {
        GeometryReader { box in
            Capsule().fill(tally.games == 0 ? Ink.stroke : Ink.coral.opacity(0.8)).overlay(alignment:.leading) {
                Capsule().fill(Ink.aqua).frame(width:box.size.width * CGFloat(tally.rate ?? 0))
            }
        }.accessibilityHidden(true)
    }
}

private struct Rate: View {
    let tally: Tally
    let size: CGFloat
    var body: some View {
        Text(tally.percent).font(Ink.number(size)).monospacedDigit().lineLimit(1)
            .foregroundStyle(tally.isSmall ? AnyShapeStyle(Ink.dim) : AnyShapeStyle(Ink.foil))
            .accessibilityLabel("胜率 " + tally.percent)
    }
}

private struct Record: View {
    let tally: Tally
    var body: some View {
        HStack(spacing:6) {
            Text("\(tally.wins) 胜").foregroundStyle(Ink.aqua)
            Text("\(tally.losses) 负").foregroundStyle(Ink.coral)
            if tally.ties > 0 { Text("\(tally.ties) 平").foregroundStyle(Ink.gold) }
        }.font(.system(size:12,weight:.medium)).monospacedDigit().lineLimit(1)
    }
}

extension Tally {
    var percent: String { rate.map { String(format:"%.0f%%",100 * $0) } ?? "—" }
}
