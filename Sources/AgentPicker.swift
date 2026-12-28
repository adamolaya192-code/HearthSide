import AppKit
import SwiftUI

/// Says which AI and model are in use, and opens the choice.
struct AgentButton: View {
    @ObservedObject var desk: AgentDesk
    let use: AIUse
    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                Text(desk.label(for: use))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Ink.dim)
            }.foregroundStyle(Ink.gold)
        }.buttonStyle(ToolButton()).fixedSize()
            .help("内容会发给 \(desk.agent.company)，用你自己的 \(desk.agent.allowance)。" + (use == .counter ? "只发对手的套牌和卡牌的文字" : "会发当时的场面、手牌、余牌和打过的牌")
                  + "，不发昵称、战绩和日志。点一下可以换 AI 和模型。")
            .accessibilityLabel("选 AI 和模型，现在是 \(desk.label(for: use))")
            .popover(isPresented: $isOpen, arrowEdge: .bottom) { AgentPicker(desk: desk, use: use) }
    }
}

/// First the AI, then a model for each use. It looks around by itself as soon as it opens.
struct AgentPicker: View {
    @ObservedObject var desk: AgentDesk
    @State var use: AIUse
    @State private var isLong = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("选 AI").font(Ink.title(15)).foregroundStyle(Ink.foil)
                    Spacer()
                    if desk.isLooking { ProgressView().controlSize(.small) }
                    Button("重新检查") { desk.look() }.buttonStyle(ToolButton()).disabled(desk.isLooking).help("再看一遍这台电脑上有哪些 AI、有没有登录")
                }.padding(.bottom, 6)
                ForEach(Agent.allCases, id: \.self) { row($0) }
                if !desk.others.isEmpty {
                    Text("另有 \(desk.others.joined(separator: "、"))，目前接不了。").font(.system(size: 12)).foregroundStyle(Ink.dim)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                        .help("它们没有合适的命令，或者不能指定模型和回答的格式。")
                }
            }
            Rectangle().fill(Ink.stroke).frame(height: 0.75)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("选模型").font(Ink.title(15)).foregroundStyle(Ink.foil)
                    Spacer()
                    Picker("用在哪里", selection: $use) {
                        ForEach(AIUse.allCases, id: \.self) { Text($0.name).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }.padding(.bottom, 6)
                let (few, rest) = desk.shown(for: use)
                ForEach(few, id: \.id) { row($0) }
                if !rest.isEmpty {
                    if isLong { ForEach(rest, id: \.id) { row($0) } }
                    Button { isLong.toggle() } label: {
                        HStack(spacing: 5) {
                            Text(isLong ? "收起" : "其他 \(rest.count) 个模型")
                            Image(systemName: isLong ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .bold))
                            Spacer(minLength: 0)
                        }.font(.system(size: 12)).foregroundStyle(Ink.dim).padding(.vertical, 8).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }.padding(16).frame(width: 372).foregroundStyle(Ink.text)
            .background(Ink.bg.padding(-60)) // also behind the arrow
            .environment(\.colorScheme, .dark)
            .onAppear { desk.look() }
    }

    private func row(_ agent: Agent) -> some View {
        let state = desk.states[agent]
        return VStack(alignment: .leading, spacing: 6) {
            Button { desk.choose(agent) } label: {
                Line(isOn: desk.agent == agent, title: agent == .codex ? "ChatGPT（Codex）" : agent.app,
                     note: "用你的 \(agent.allowance)，内容发给 \(agent.company)") {
                    switch state {
                    case .ready: Text("可以用").foregroundStyle(Ink.aqua)
                    case .signedOut: Text("还没登录").foregroundStyle(Ink.gold)
                    case .missing: Text("没有安装").foregroundStyle(Ink.dim)
                    case .unknown: Text("没查到，请重新检查").foregroundStyle(Ink.gold)
                    case nil: Text("检查中").foregroundStyle(Ink.dim)
                    }
                }.opacity(state == .missing && desk.agent != agent ? 0.55 : 1)
            }.buttonStyle(.plain).disabled(state != .ready)
                .accessibilityAddTraits(desk.agent == agent ? .isSelected : [])
            if state == .signedOut {
                HStack(spacing: 8) {
                    Text(agent == .codex ? "打开 ChatGPT 登录，再重新检查。" : "在「终端」粘贴命令登录，再重新检查。")
                        .font(.system(size: 12)).foregroundStyle(Ink.gold).fixedSize(horizontal: false, vertical: true)
                    if agent == .claude {
                        Spacer(minLength: 0)
                        Button(copied ? "已复制" : "复制命令") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("claude auth login", forType: .string)
                            copied = true
                        }.buttonStyle(ToolButton()).fixedSize().help("claude auth login")
                    }
                }.padding(.leading, 25).padding(.bottom, 8)
            }
        }
    }
    private func row(_ model: AIModel) -> some View {
        let isOn = desk.model(for: use).id == model.id, time = desk.time(model, for: use)
        return Button { desk.choose(model, for: use) } label: {
            Line(isOn: isOn, title: model.name, note: desk.note(model, for: use)) {
                Text(time.map { "约 \(Int($0.seconds.rounded())) 秒" } ?? "还没用过").monospacedDigit().foregroundStyle(Ink.dim)
                    .help(time.map { $0.isOwn ? "你最近几次的用时，取中间的一次" : "开发时测的，你用过以后换成你自己的用时" } ?? "用过以后，这里显示大约要多久")
            }
        }.buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private struct Line<Side: View>: View {
        let isOn: Bool, title: String, note: String?
        @ViewBuilder let side: Side
        @State private var isOver = false
        var body: some View {
            HStack(spacing: 10) {
                Image(systemName: isOn ? "largecircle.fill.circle" : "circle").font(.system(size: 14)).foregroundStyle(isOn ? Ink.gold : Ink.dim)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    if let note { Text(note).font(.system(size: 12)).foregroundStyle(Ink.dim) }
                }
                Spacer(minLength: 8)
                side.font(.system(size: 12))
            }.padding(.horizontal, 1).padding(.vertical, 7).background(isOver ? Color.white.opacity(0.04) : .clear)
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.055)).frame(height: 0.5) }
                .contentShape(Rectangle()).onHover { isOver = $0 }
        }
    }
}
