import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

struct PipelineView: View {
    let state: DeliveryState
    @Environment(Workspace.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        GeometryReader { bounds in
            let compact = bounds.size.width < 900
            ZStack(alignment: .trailing) {
                VStack(spacing: 0) {
                    PageHeader(page: .pipeline) { compactHeader in
                        FactoryToolbar(state: state, compact: compactHeader)
                    }
                    if !state.notice.isEmpty {
                        Notice(title: state.notice)
                    } else if state.data.tasks.isEmpty &&
                                (state.tab != .timeline ||
                                 (model.approvals.items.isEmpty && model.approvals.issue.isEmpty && !model.phone.enabled)) {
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
                    LaunchToast(feedback: feedback, state: state)
                    .id(feedback.id).padding(.bottom, state.inspected == nil ? 24 : 72)
                    .offset(x: bounds.size.width * 0.045)
                    .transition(reduced ? .identity : .opacity.combined(with: .offset(y: 18)).combined(with: .scale(scale: 0.97)))
                }
            }
            .animation(reduced ? nil : FactoryStyle.motion, value: state.selected)
            .animation(reduced ? nil : .spring(duration: 0.36, bounce: 0.16), value: state.launch?.id)
            .animation(reduced ? nil : .easeOut(duration: 0.17), value: state.tab)
            .environment(\.factoryAnimating, state.visible && state.windowVisible && state.preview == nil && !reduced)
        }.background(Theme.canvas)
            .onChange(of: model.config.value, initial: true) { state.configure(model.config.value) }
    }

    @ViewBuilder private func content(_ compact: Bool) -> some View {
        switch state.tab {
        case .factory: FactoryOverview(state: state, compact: compact)
        case .timeline: WorkTimeline(state: state, compact: compact)
        case .history: HistoryView(state: state)
        case .digest: DigestView(state: state)
        }
    }
}

private struct FactoryToolbar: View {
    @Bindable var state: DeliveryState
    let compact: Bool
    @Environment(Workspace.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let items = state.items
        HStack(spacing: compact ? 5 : 9) {
            InsetSeg(items: DeliveryTab.allCases.map(\.title), selected: $state.tab.choiceIndex,
                     compact: compact)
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
            ActionButton("", icon: "arrow.clockwise", spinning: state.loading) {
                model.approvals.refresh()
                state.reload()
            }
                .help("刷新打卡记录").controlLabel("刷新打卡记录")
        }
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
                .overlay { if active { Capsule().strokeBorder(Theme.line, lineWidth: Theme.pixel) } }
        }.buttonStyle(.plain).focusEffectDisabled().controlID("focus-" + kind.rawValue)
            .help(active ? "返回未收工任务" : "只看" + label)
    }
}

private struct FactoryEmpty: View {
    @Environment(Workspace.self) private var model
    let state: DeliveryState
    @State private var copied = false

    var body: some View {
        let agents = state.skillAgents
        let ready = !agents.isEmpty && agents.allSatisfy { state.installed.contains($0.client) }
        VStack(spacing: 17) {
            MeridianMark(size: 36)
            Text(ready ? "等待第一条任务进展" : "让 Agent 在这里汇报进展").ui(19, .semibold)
            if agents.isEmpty {
                Text("在系统设置中启用 Agent，并填写 Skill 目录。").ui(13, .regular, Theme.control)
                ActionButton("打开系统设置", kind: .outline) { model.navigate(.settings) }
            } else {
                Text(ready ? "把任务交给已就绪的 Agent，就能在这里查看进展。" : "同步 Skill 后，Agent 就能在这里打卡。")
                    .ui(13, .regular, Theme.control)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190))], spacing: 12) {
                        ForEach(agents) { agent in
                            let synced = state.installed.contains(agent.client)
                            HStack(spacing: 6) {
                                AgentLogo(agent: agent)
                                Text(agent.name).lineLimit(1).help(agent.name)
                                Text(synced ? "已就绪" : "待同步").foregroundStyle(synced ? Theme.done : Theme.control)
                            }.ui(12, .medium)
                        }
                    }
                }
                .frame(maxWidth: 510, maxHeight: min(140, CGFloat((agents.count + 1) / 2) * 32))
                .scrollBounceBehavior(.basedOnSize)
                if !ready {
                    ActionButton(copied ? "已复制，去终端粘贴运行" : "复制安装命令", icon: "doc.on.doc", kind: .outline) {
                        state.actions.copy("~/.local/bin/meridian skill install --target all")
                        copied = true
                    }
                }
            }
        }.padding(.bottom, 56).frame(maxWidth: .infinity, maxHeight: .infinity)
            .controlID("factory-empty")
    }
}
