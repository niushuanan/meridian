import SwiftUI
import Instrument
import WorkbenchCore

private let presets = [("近 6 小时", "近 6 小时实时日志"), ("今日至今", "今日至今（00:00–当前）"), ("昨天全天", BoardRun.yesterday)]

extension BoardState {
    func retryCollection(_ run: BoardRun) {
        let targets = snapshot.configuredEnvironments.filter(run.environments.contains)
        guard !targets.isEmpty else { tool = .environments; return }
        collectEnvs = targets
        let windows = run.windows.isEmpty ? [BoardRun.yesterday] : run.windows
        customWindow = windows.compactMap { BoardRange(label: $0, zone: config.monitor.zone) }.first
        collectWindows = presets.map(\.1).filter(windows.contains)
        tool = .collector
    }
}

struct BoardCollectorPanel: View {
    @Bindable var state: BoardState
    @Environment(Workspace.self) private var workspace

    var body: some View {
        let names = state.snapshot.configuredEnvironments
        let missingRepository = state.profile.map {
            BoardRouting(profile: $0).workspaces(in: state.config, matching: state.workspacePath).isEmpty
        } ?? false
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                SpriteView(size: 24, poster: 0)
                let title = "选时段让 " + workspace.agentName + " 巡检"
                Text(title).ui(15, .semibold).fixedSize(horizontal: false, vertical: true).scrollTargetFrame(title)
                Spacer(minLength: 0)
                if !names.isEmpty && !missingRepository {
                    ActionButton("管理环境") { state.tool = .environments }.controlID("board-collector-manage")
                }
            }
            if names.isEmpty {
                Text(state.environmentSetup.detail).ui(12.5, .regular, Theme.control)
                ActionButton(state.environmentSetup.action, kind: .primary) { state.tool = .environments }
                    .controlID("board-collector-add")
            } else if missingRepository {
                Text("请先为巡检选择可派发的代码仓库。").ui(12.5, .regular, Theme.control)
                ActionButton("选择代码仓库") { state.tool = .environments }.controlID("board-collector-repository")
            } else {
                ScrollView {
                    BoardWrap(spacing: 4) {
                        ForEach(names, id: \.self) { env in
                            choice(env, selected: state.collectEnvs.contains(env)) { toggle(&state.collectEnvs, env) }
                                .controlLabel(env)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: 60).fixedSize(horizontal: false, vertical: true)
                Hairline()
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                          spacing: 4) {
                    ForEach(presets.indices, id: \.self) { index in
                        let (title, value) = presets[index]
                        choice(title, selected: state.collectWindows.contains(value)) {
                            toggle(&state.collectWindows, value)
                        }.controlID("board-window-\(index)")
                    }
                    choice("自定义时间段", selected: state.customWindow != nil) {
                        if state.customWindow == nil {
                            state.customWindow = BoardRange(zone: state.config.monitor.zone)
                            state.collectWindows.removeAll()
                        } else { state.customWindow = nil }
                    }.controlID("board-window-custom")
                }
                if let range = Binding($state.customWindow) {
                    Hairline()
                    BoardRangePicker(range: range)
                }
                HStack(spacing: 6) {
                    if let selection = state.customWindow {
                        Text(selection.issue ?? selection.label ?? "")
                            .ui(11.5, .medium, selection.issue == nil ? Theme.control : Theme.failed)
                            .monospacedDigit().controlID("board-range-summary")
                    } else {
                        Text("可选多个环境和时段").ui(12, .regular, Theme.control)
                    }
                    Spacer(minLength: 0)
                    ActionButton(state.collecting ? "等待回执…" : "立即巡检", kind: .primary, height: 32,
                                 action: state.triggerCollect)
                        .disabled(state.collecting || state.collectEnvs.isEmpty || state.customWindow?.issue != nil ||
                                  (state.collectWindows.isEmpty && state.customWindow == nil))
                        .controlID("board-collect-submit")
                }
            }
        }
        .padding(20).frame(width: 438).controlID("board-collector-card")
    }

    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").ui(10, .semibold, selected ? Theme.ink : .clear)
                Text(title).ui(12.5, selected ? .semibold : .regular, selected ? Theme.ink : Theme.control)
            }
            .padding(.horizontal, 10).frame(height: 28)
            .background(selected ? Theme.selection : Theme.inset, in: Capsule())
            .contentShape(Capsule())
        }.buttonStyle(.plain).focusEffectDisabled().accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func toggle(_ list: inout [String], _ value: String) {
        if let index = list.firstIndex(of: value) { list.remove(at: index) } else { list.append(value) }
    }
}
