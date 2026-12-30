import SwiftUI
import Instrument
import WorkbenchCore

extension BoardRoutePlan {
    var destination: String {
        if isNewConversation { return "新对话" }
        return "续聊「" + (conversationTitle.isEmpty ? conversationID : conversationTitle) + "」"
    }
}

struct BoardRouteCapsule: View {
    let state: BoardState
    let pin: BoardPin
    @State private var open = false
    @State private var hovered = false

    var body: some View {
        let pending = state.pendingDispatches[pin.id]
        let locked = state.sending || pending != nil
        let plan = pending?.target.plan ?? state.route(for: pin)
        let project = WorkProject.assigned(plan.workspace, in: state.config, profile: state.profile ?? home)
            ?? WorkProject(plan.workspace, rules: state.config.projects).displayName
        let target = project.isEmpty ? "选择工作区" : project + " / " + plan.destination
        let flow = state.loopName(plan.collab)
        let agent = state.receiver(plan)
        let label = HStack(spacing: 8) {
            if let agent { AgentLogo(agent: agent).help(agent.name) }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    Text(flow).ui(12, .semibold, HudPalette.primary)
                    Text(target).ui(12, .medium, HudPalette.secondary)
                }.fixedSize()
                VStack(alignment: .leading, spacing: 1) {
                    Text(flow).ui(11.5, .semibold, HudPalette.primary)
                    Text(target).ui(11.5, .regular, HudPalette.secondary).lineLimit(1)
                }
            }
            if !locked { Image(systemName: "chevron.up").ui(10, .semibold, HudPalette.muted) }
        }
        .padding(.horizontal, 14).frame(height: 38)
        .background(!locked && hovered ? HudPalette.hover : HudPalette.surface, in: Capsule())
        .contentShape(Capsule())
        if locked {
            label
        } else {
            Button {
                open.toggle()
            } label: { label }
            .buttonStyle(.plain).focusEffectDisabled().onHover { hovered = $0 }
            .controlID("board-route").help([agent?.name, flow, target].compactMap { $0 }.joined(separator: " · "))
            .background {
                if open && state.visible {
                    SelectAnchor(width: 392, aboveTrailing: true, close: { open = false }) {
                        BoardRouteList(state: state, pin: pin) { open = false }
                    }
                }
            }
            .onChange(of: state.visible) { if !state.visible { open = false } }
        }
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
            let choices = state.collaborationChoices
            if choices.count > 1 || !choices.contains(plan.collab) {
                ScrollView(.horizontal) {
                    InsetSeg(items: choices.map(state.loopName), selected: Binding(
                        get: { choices.firstIndex(of: plan.collab) ?? -1 },
                        set: { index in
                            var next = plan
                            next.collab = choices[index]
                            state.routes[pin.id] = next
                        }
                    ), itemWidth: 180)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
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
                let message = options == nil ? "正在读取项目与对话…" : "暂无可用项目，请先在助手页设置路由范围。"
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
                Image(systemName: target.isNewConversation ? "folder" : "text.bubble").ui(13, .medium, Theme.control)
                Text(option.projectName).ui(12.5, .medium).lineLimit(1)
                Text("/").ui(12, .regular, Theme.muted)
                Text(target.destination).ui(12.5, .regular, Theme.ink2).lineLimit(1)
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark").ui(11, .semibold) }
            }
            .padding(.horizontal, 10).frame(height: 38)
            .insetWell(radius: 8, color: selected ? Theme.selection : hover == option.id ? Theme.pill : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().onHover { hover = $0 ? option.id : nil }
        .controlID("board-target-" + option.id)
        .help(option.summary.isEmpty ? target.workspace + " / " + target.destination : option.summary)
    }
}
