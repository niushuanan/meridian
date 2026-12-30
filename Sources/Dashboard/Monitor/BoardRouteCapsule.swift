import SwiftUI
import Instrument
import WorkbenchCore

extension BoardRoutePlan {
    var destination: String {
        if isNewConversation { return "新对话" }
        return "续聊「" + (conversationTitle.isEmpty ? conversationID : conversationTitle) + "」"
    }

    var projectName: String { WorkProject(workspace).displayName }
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
        let target = plan.projectName + " / " + plan.destination
        let label = HStack(spacing: 8) {
            ClientMark(client: .antigravity)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    Text(plan.collab.label).ui(12, .semibold, HudPalette.primary)
                    Text(target).ui(12, .medium, HudPalette.secondary)
                }.fixedSize()
                VStack(alignment: .leading, spacing: 1) {
                    Text(plan.collab.label).ui(11.5, .semibold, HudPalette.primary)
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
                state.refreshTargets()
                open.toggle()
            } label: { label }
            .buttonStyle(.plain).focusEffectDisabled().onHover { hovered = $0 }
            .controlID("board-route").help(plan.collab.label + " · " + target)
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
            InsetSeg(items: BoardCollabMode.allCases.map(\.label), selected: Binding(
                get: { plan.collab == .agCodex ? 0 : 1 },
                set: { i in
                    var next = plan
                    next.collab = BoardCollabMode.allCases[i]
                    state.routes[pin.id] = next
                }
            ), itemWidth: 180)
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
        .task {
            guard let profile = state.profile else { options = []; return }
            do { options = try await Self.read(profile) }
            catch { issue = error.localizedDescription }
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
