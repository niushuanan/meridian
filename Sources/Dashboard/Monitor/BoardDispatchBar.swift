import SwiftUI
import Instrument
import WorkbenchCore

extension BoardRoutePlan {
    var destination: String {
        if isNewConversation { return "新对话" }
        return conversationTitle.isEmpty ? "继续原对话" : "续聊「" + conversationTitle + "」"
    }
}

struct BoardDispatchBar: View {
    let state: BoardState
    let pin: BoardPin
    let active: Bool
    @State private var open = false
    @State private var hovered = false

    var body: some View {
        let pending = state.pendingDispatches[pin.id]
        let locked = state.sending || pending != nil
        let plan = pending?.target.plan ?? state.route(for: pin)
        let project = state.destinationName(plan)
        let target = project.isEmpty ? "选择工作区" : project + " · " + plan.destination
        let agent = state.receiver(plan)
        let choices = state.collaborationChoices
        HStack(spacing: 8) {
            Text("派发至").ui(12, .medium, Theme.control).fixedSize()
            Button { open.toggle() } label: {
                HStack(spacing: 6) {
                    if let agent { AgentLogo(agent: agent, size: 15) }
                    Text(target).ui(12.5, .medium, Theme.ink).lineLimit(1)
                    if !locked { Image(systemName: "chevron.down").ui(9, .medium, Theme.control) }
                }
                .padding(.horizontal, 6).frame(height: 28)
                .insetWell(radius: Theme.rowRadius, color: hovered && !locked ? Theme.pill : .clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).focusEffectDisabled().onHover { hovered = $0 }
            .controlID(active && !locked ? "board-route" : "").help([agent?.name, target].compactMap { $0 }.joined(separator: " · "))
            .background {
                if open && active && state.visible {
                    SelectAnchor(width: 392, close: { open = false }) {
                        BoardRouteList(state: state, pin: pin) { open = false }
                    }
                }
            }
            .onChange(of: active && state.visible) { _, visible in if !visible { open = false } }
            Spacer(minLength: 0)
            if choices.count > 1 || !choices.contains(plan.collab) {
                Text("模式").ui(12, .regular, Theme.control).fixedSize()
                SelectMenu(value: plan.collab, options: choices.map { SelectOption($0, state.loopName($0)) },
                           maxWidth: 206, prompt: "重新选择") { mode in
                    var next = plan
                    next.collab = mode
                    state.routes[pin.id] = next
                }.controlID(active ? "board-route-mode" : "")
            }
        }
        .frame(height: 34).disabled(locked).controlID(active ? "board-dispatch-bar" : "")
    }
}

private struct BoardRouteList: View {
    let state: BoardState
    let pin: BoardPin
    let close: () -> Void
    @State private var options: [BoardRouteOption]?
    @State private var issue = ""
    @State private var hover: String?

    var body: some View {
        let plan = state.route(for: pin)
        VStack(alignment: .leading, spacing: 12) {
            Text("项目与对话").ui(12, .medium, Theme.control).padding(.horizontal, 6)
            if let options, !options.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(options) { option in
                            row(option, plan: plan)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(248, CGFloat(options.count) * 40))
            } else {
                let agent = state.workspace?.agentName ?? Page.agent.title
                let message = options == nil ? "正在读取项目与对话…" : "还没有可用项目，请先在 \(agent) 的路由范围里添加目录。"
                Text(issue.isEmpty ? message : issue).ui(12.5, .regular, Theme.control)
                    .fixedSize(horizontal: false, vertical: true).padding(6)
            }
        }
        .padding(14).frame(width: 392).floatingPanel(radius: 14)
        .controlID("board-route-list")
        .task(id: state.config) {
            issue = ""
            options = nil
            guard let profile = state.profile else { options = []; return }
            do {
                let rows = try await Self.read(profile)
                if !Task.isCancelled { options = rows }
            } catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }

    nonisolated private static func read(_ profile: URL) async throws -> [BoardRouteOption] {
        try BoardRouting(profile: profile).options()
    }

    private func row(_ option: BoardRouteOption, plan: BoardRoutePlan) -> some View {
        let target = option.plan
        let selected = plan.workspace == target.workspace && plan.conversationID == target.conversationID
        return Button {
            var next = target
            next.collab = plan.collab
            state.routes[pin.id] = next
            close()
        } label: {
            HStack(spacing: 9) {
                Text(option.projectName).ui(12.5, .medium).lineLimit(1)
                Text("·").ui(12, .regular, Theme.muted)
                Text(target.destination).ui(12.5, .regular, Theme.ink2).lineLimit(1)
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark").ui(11, .semibold) }
            }
            .padding(.horizontal, 10).frame(height: 38)
            .insetWell(radius: 8, color: hover == option.id ? Theme.pill : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().onHover { hover = $0 ? option.id : nil }
        .controlID("board-target-" + option.id)
        .help(option.summary.isEmpty ? target.workspace + " / " + target.destination : option.summary)
    }
}
