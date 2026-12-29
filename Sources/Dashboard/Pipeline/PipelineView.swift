import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

struct PipelineView: View {
    let state: DeliveryState
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        GeometryReader { bounds in
            let compact = bounds.size.width < 900
            ZStack(alignment: .trailing) {
                VStack(spacing: 0) {
                    FactoryToolbar(state: state, compact: compact)
                    if !state.notice.isEmpty {
                        Notice(title: state.notice)
                    } else if state.data.tasks.isEmpty && state.tab != .factory {
                        if state.loading { Notice(title: "正在读打卡记录") }
                        else { FactoryEmpty(state: state) }
                    } else {
                        content(compact)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .accessibilityHidden(state.inspected != nil)
                if let item = state.inspected {
                    Theme.ink.opacity(0.055).contentShape(Rectangle()).onTapGesture { state.selected = nil }
                        .transition(.opacity).accessibilityHidden(true)
                    DecisionDrawer(state: state, item: item)
                        .frame(width: Theme.inspectorWidth)
                        .transition(reduced ? .identity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
            .clipped()
            .overlay(alignment: .bottom) {
                if state.preview == nil, let feedback = state.launch {
                    LaunchToast(feedback: feedback, actions: state.actions) {
                        if feedback.id == state.launch?.id { state.launch = nil }
                    }
                    .id(feedback.id).padding(.bottom, 24)
                    .offset(x: bounds.size.width * 0.045)
                    .transition(reduced ? .identity : .opacity.combined(with: .offset(y: 18)).combined(with: .scale(scale: 0.97)))
                }
            }
            .animation(reduced ? nil : FactoryStyle.motion, value: state.selected)
            .animation(reduced ? nil : .spring(duration: 0.36, bounce: 0.16), value: state.launch?.id)
            .animation(reduced ? nil : .easeOut(duration: 0.17), value: state.tab)
            .environment(\.factoryAnimating, state.visible && state.windowVisible && state.preview == nil && !reduced)
        }.background(Theme.canvas)
    }

    @ViewBuilder private func content(_ compact: Bool) -> some View {
        switch state.tab {
        case .timeline: WorkTimeline(state: state, compact: compact)
        case .factory: FactoryOverview(state: state, compact: compact)
        case .history: HistoryView(state: state)
        case .digest: DigestView(state: state)
        }
    }
}

private struct FactoryToolbar: View {
    @Bindable var state: DeliveryState
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let items = state.items
        HStack(spacing: compact ? 5 : 9) {
            if !compact { Text("交付流水线").ui(15, .semibold).fixedSize().padding(.trailing, 4) }
            TracklessSeg(items: DeliveryTab.allCases.map(\.title), selected: $state.tab.choiceIndex,
                         compact: compact, height: 27, filled: true)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                forState(.needsYou, "等你拍板", items.count { $0.state == .needsYou })
                forState(.working, "干活中", items.count { $0.state == .working })
                forState(.done, "今日搞定", state.completedToday.count)
            }
            SelectMenu(value: state.project, options: [SelectOption("", "全部项目")] +
                       state.data.projects.map { SelectOption($0, $0) }, maxWidth: compact ? 94 : 118) {
                state.project = $0
            }.controlID("pipeline-project")
            ActionButton("", icon: "arrow.clockwise", spinning: state.loading) { state.reload() }
                .help("刷新打卡记录").controlLabel("刷新打卡记录")
        }
        .padding(.horizontal, compact ? 12 : 20).frame(height: 52)
        .background { WindowHandle() }.ruled()
    }

    private func forState(_ kind: WorkState, _ label: String, _ n: Int) -> some View {
        let active = state.filter == kind
        return Button { state.focus(kind) } label: {
            HStack(spacing: 4) {
                Text("\(n)").contentTransition(reduced ? .identity : .numericText())
                    .animation(reduced ? nil : FactoryStyle.motion, value: n)
                Text(label)
                if active { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)) }
            }.ui(compact ? 11.5 : 12, .medium, kind.ink).fixedSize()
                .padding(.horizontal, compact ? 7 : 10).frame(height: 26)
                .background(kind.wash, in: Capsule())
                .overlay { if active { Capsule().strokeBorder(kind.ink.opacity(0.42), lineWidth: Theme.pixel) } }
        }.buttonStyle(.plain).focusEffectDisabled().controlID("focus-" + kind.rawValue)
            .help(active ? "返回未收工任务" : "只看" + label)
    }
}

private struct FactoryEmpty: View {
    let state: DeliveryState
    @State private var copied = false

    var body: some View {
        let ready = state.installed.count == 2
        VStack(spacing: 17) {
            HStack(spacing: 18) {
                ClientEmblem(client: .antigravity, size: 32)
                Image(systemName: "arrow.right").ui(13, .medium, Theme.faint)
                MeridianMark(size: 36)
                Image(systemName: "arrow.left").ui(13, .medium, Theme.faint)
                ClientEmblem(client: .codex, size: 32)
            }.padding(.bottom, 7)
            Text(ready ? "都准备好啦，等第一声开工！" : "让 AI 来这里打个卡").ui(19, .semibold)
            Text(ready ? "交给 Antigravity 或 Codex 一件事，它就会来这里报进展～" :
                    "装好 Skill，交给 Antigravity 或 Codex 一件事，它就会来这里报进展～")
                .ui(13, .regular, Theme.control)
            HStack(spacing: 22) {
                skill(.antigravity)
                skill(.codex)
            }
            if !ready {
                ActionButton(copied ? "已复制，去终端粘贴运行吧" : "复制安装命令", icon: "doc.on.doc", kind: .outline) {
                    state.actions.copy("~/.local/bin/meridian skill install --target all")
                    copied = true
                }
            }
        }.padding(.bottom, 56).frame(maxWidth: .infinity, maxHeight: .infinity)
            .controlID("factory-empty")
    }

    private func skill(_ client: WorkClient) -> some View {
        let ready = state.installed.contains(client)
        return HStack(spacing: 6) {
            Image(systemName: ready ? "checkmark" : "arrow.down.to.line")
            Text(client.name + (ready ? " 已就绪" : " 待安装或更新"))
        }.ui(12, .medium, ready ? Theme.done : Theme.control)
    }
}
