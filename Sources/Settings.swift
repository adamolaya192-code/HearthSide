import SwiftUI

struct Preferences: View {
    @ObservedObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @AppStorage("showCardStrips") private var showArt = true
    private var cardDate: String {
        guard let day = app.cardSource?.modified else { return "游戏出新卡后，在这里更新" }
        return "数据日期 " + day.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN"))) + "，出新卡后可在此更新"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("浮窗设置").font(Ink.title(20)).foregroundStyle(Ink.foil)
                Spacer()
                Button("恢复自动排布") {
                    app.scale = 1; app.opacity = 0.94; app.resetLayout?()
                }.buttonStyle(ToolButton())
            }
            HStack {
                Text("浮窗缩放").frame(width: 52, alignment: .leading)
                Slider(value: $app.scale, in: AppState.scales, step: 0.05)
                Text("\(Int((app.scale * 100).rounded()))%").monospacedDigit().frame(width: 44)
            }
            HStack {
                Text("不透明度").frame(width: 52, alignment: .leading)
                Slider(value: $app.opacity, in: 0.4...1, step: 0.02)
                Text("\(Int((app.opacity * 100).rounded()))%").monospacedDigit().frame(width: 44)
            }
            HStack {
                Toggle("卡牌插画", isOn: $showArt)
                Spacer()
                Toggle("悬停看牌", isOn: $app.hoverCards)
                Spacer()
                Toggle("关联牌", isOn: $app.showRelated).disabled(!app.hoverCards)
                    .help("悬停时列出一张牌能带来哪些牌。右侧浮窗还会列出手里有关联牌、但牌库中没有的牌。")
                Spacer()
                Toggle("抽牌向左滑出", isOn: $app.animateDraws)
            }
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("对局中的 AI 分析").font(.headline)
                    AdviceTerms(desk: app.ai)
                        .font(.callout).foregroundStyle(Ink.dim).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle("对局中的 AI 分析", isOn: $app.adviceOn).labelsHidden()
            }
            VStack(alignment: .leading, spacing: 6) {
                Picker("什么时候分析", selection: $app.adviceByClick) {
                    Text("自动分析").tag(false)
                    Text("点击分析").tag(true)
                }.labelsHidden().pickerStyle(.segmented)
                Text(app.adviceByClick ? "点一下按钮才分析一次，最省额度。对手的回合里也能点，会提前分析你的下一回合。"
                     : "轮到你、要你选牌，或者打了建议以外的牌时，自己开始分析。一局约 10 到 20 次，长局更多，更费额度。")
                    .font(.callout).foregroundStyle(Ink.dim).fixedSize(horizontal: false, vertical: true)
            }.disabled(!app.adviceOn).opacity(app.adviceOn ? 1 : 0.45)
            HStack {
                Text("用哪个 AI 和模型").foregroundStyle(Ink.gold)
                Spacer()
                AgentButton(desk: app.ai, use: .advice)
            }.disabled(!app.adviceOn).opacity(app.adviceOn ? 1 : 0.45)
            HStack {
                Text("稀有度").foregroundStyle(Ink.gold)
                Spacer()
                RarityGuide()
            }
            Text("浮窗默认跟随屏幕和游戏窗口。拖动会记住位置，可随时恢复自动排布。卡面会按最近用的套牌提前下载，离线时显示中文效果。")
                .font(.callout).foregroundStyle(Ink.dim).fixedSize(horizontal: false, vertical: true)
            Toggle("锁定位置，鼠标点击穿透到游戏", isOn: $app.locked)
            Text("⌃⌥L  锁定或解锁拖动      ⌃⌥H  显示或隐藏浮窗").foregroundStyle(Ink.dim).font(.callout)
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("连续对局长日志").font(.headline)
                    Text(app.extended ? "已设置取消单个日志的大小上限" : "默认上限可能导致后续对局中断").font(.callout).foregroundStyle(Ink.dim)
                }
                Spacer()
                Button(app.extended ? "恢复原设置" : "开启长日志") { app.configure(!app.extended) }
                    .buttonStyle(ToolButton()).disabled(app.extended && !LogSettings().canUndo)
            }
            Text(app.message ?? "仅在游戏退出时修改 client.config。长日志会占用更多磁盘空间，重新启动游戏后生效。")
                .font(.callout).foregroundStyle(Ink.dim).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("卡牌数据").font(.headline)
                    Text(app.cardNote ?? cardDate).font(.callout).foregroundStyle(Ink.dim).lineLimit(2)
                }
                Spacer()
                if app.updatingCards { ProgressView().controlSize(.small) }
                Button("检查更新") { app.updateCards() }
                    .buttonStyle(ToolButton()).disabled(app.updatingCards || app.cardSource == nil)
            }
            HStack {
                Button("打开日志目录") { NSWorkspace.shared.open(Paths.logs) }.buttonStyle(ToolButton())
                Spacer()
                Button("完成") { dismiss() }.buttonStyle(ToolButton(strong: true)).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 425).sheetChrome()
    }
}

/// Changes with the chosen AI, which the settings themselves don't follow.
private struct AdviceTerms: View {
    @ObservedObject var desk: AgentDesk
    var body: some View {
        Text("对局时倒计时旁多一个按钮，告诉你这回合怎么打。会把当时的场面、手牌、余牌和打过的牌发给 \(desk.agent.company)，用你自己的 \(desk.agent.allowance)，不含昵称。")
    }
}

struct ImportDeck: View {
    @ObservedObject var app: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var failure: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("导入备用套牌").font(Ink.title(20)).foregroundStyle(Ink.foil)
            Text("优先识别本局实际排队的套牌。仅在自动识别失败时使用备用套牌，退出游戏后清除。")
                .font(.callout).foregroundStyle(Ink.dim).fixedSize(horizontal: false, vertical: true)
            if let deck = app.fallback { Text("已导入 · " + deck.name).foregroundStyle(Ink.aqua) }
            TextEditor(text: $text).font(.system(size: 12, design: .monospaced)).scrollContentBackground(.hidden)
                .padding(8).background(Ink.tile, in: RoundedRectangle(cornerRadius: 8)).frame(height: 120)
            if let failure { Text(failure).foregroundStyle(Ink.coral) }
            HStack {
                Button("粘贴") { text = NSPasteboard.general.string(forType: .string) ?? "" }.buttonStyle(ToolButton())
                if app.fallback != nil {
                    Button("清除") { app.fallback = nil; app.refresh?(); dismiss() }.buttonStyle(ToolButton())
                }
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(ToolButton()).keyboardShortcut(.cancelAction)
                Button("导入") {
                    app.importDeck(text) { reason in
                        if let reason { failure = reason } else { dismiss() }
                    }
                }.buttonStyle(ToolButton(strong: true)).disabled(text.isEmpty).keyboardShortcut(.defaultAction)
            }
        }.padding(23).frame(width: 440).sheetChrome()
    }
}
