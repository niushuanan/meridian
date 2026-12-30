import SwiftUI
import Instrument
import MenuPanel
import WorkbenchCore

struct LaunchFeedback: Identifiable {
    let id = UUID()
    let started = Date()
    let client: WorkClient
    let title, detail: String
    let failed: Bool
    var permission = false

    init(_ source: WorkSource, agent: AgentProfile, result: ConversationResult) {
        client = source.client
        failed = false
        switch result {
        case .opened:
            title = "已打开 \(agent.name) 对话"
            detail = source.searchText
        case .needsAccessibility:
            permission = true
            title = AntigravityTarget(source).copiesID ? "已复制会话 ID" : "已复制对话标题"
            detail = "在 \(agent.name) 按 ⌘K 粘贴即可。开启辅助功能权限后，可一步直达具体对话。"
        case .terminal:
            title = "已在终端打开 \(agent.name)"
            detail = "已带上这次的会话 ID。"
        case .copied:
            title = "已复制会话 ID"
            detail = agent.name
        }
    }

    init(_ source: WorkSource, agent: AgentProfile, failure: String) {
        client = source.client
        failed = true
        title = "未能打开 \(agent.name) 对话"
        detail = failure
    }

    init(completing item: WorkItem, failure: String? = nil) {
        client = item.latest.client
        failed = failure != nil
        title = failed ? "未能标记收工" : "已标记收工"
        detail = failure ?? item.title
    }
}

struct LaunchToast: View {
    let feedback: LaunchFeedback
    let state: DeliveryState
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var animating: Bool { state.windowVisible && !reduced && !feedback.permission }
    private func close() {
        if feedback.id == state.launch?.id { state.launch = nil }
    }
    private var lifetime: Double { feedback.failed ? 6 : 2.6 }

    var body: some View {
        HStack(spacing: 14) {
            Button(action: close) {
                LaunchEmblem(agent: state.agents.identity(feedback.client), rotating: animating)
            }.buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("关闭提示")
            VStack(alignment: .leading, spacing: 5) {
                Button(action: close) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(feedback.title).ui(14, .semibold, feedback.failed ? Theme.failed : Theme.ink)
                        Text(feedback.detail).ui(12, .regular, Theme.control).lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).focusEffectDisabled().controlID("launch-toast").accessibilityHint("点击关闭")
                if feedback.permission {
                    ActionButton("打开辅助功能设置", icon: "arrow.up.right", kind: .outline) {
                        if state.actions.openAccessibilitySettings() { close() }
                    }.controlID("accessibility-settings")
                }
            }
            if feedback.permission {
                ActionButton("", icon: "xmark", action: close).controlLabel("关闭提示")
            }
        }.padding(.horizontal, 17).padding(.vertical, 14)
                .frame(width: 374)
                .background(.ultraThinMaterial)
                .background(Theme.canvas.opacity(0.94))
                .overlay(alignment: .bottom) {
                    if animating {
                        TimelineView(.animation(minimumInterval: 1.0 / 30)) { clock in
                            let remaining = max(0, 1 - clock.date.timeIntervalSince(feedback.started) / lifetime)
                            GeometryReader { bounds in
                                Capsule().fill(Theme.series[1].opacity(0.75))
                                    .frame(width: bounds.size.width * remaining)
                            }
                        }.frame(height: 1.5).padding(.horizontal, 17)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous)).hairline(radius: 17)
        .task(id: state.windowVisible) {
            guard state.windowVisible, !feedback.permission else { return }
            let remaining = lifetime + feedback.started.timeIntervalSinceNow
            if remaining > 0 {
                do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            }
            close()
        }
    }
}
