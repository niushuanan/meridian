import SwiftUI
import Instrument
import WorkbenchCore

struct AgentCapsules: View {
    static let pageSpacing: CGFloat = 10
    static let pageRouteHeight: CGFloat = 42

    let state: AgentState
    let room: CGFloat
    var width: CGFloat? = nil
    var ceiling: CGFloat = 248
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let gap: CGFloat = 4
        let routeHeight: CGFloat = state.floating ? 40 : Self.pageRouteHeight
        VStack(spacing: state.floating ? 8 : Self.pageSpacing) {
            RouteCapsule(state: state, height: routeHeight)
                .overlay(alignment: .top) {
                    if state.expanded {
                        CandidateDropdown(state: state)
                            .fixedSize(horizontal: false, vertical: true)
                            .modifier(HudSurface(floating: state.floating, radius: 16, fill: HudPalette.elevated, bridgeAbove: gap))
                            .offset(y: routeHeight + gap)
                    }
                }
                .zIndex(2)
            PromptCapsule(state: state)
                .scrollTargetFrame("agent-prompt")
                .opacity(state.expanded ? 0.76 : 1)
                .allowsHitTesting(!state.expanded)
                .accessibilityHidden(state.expanded)
        }
        .frame(width: width ?? 448)
        .overlay(alignment: .topLeading) {
            if state.presetMenuOpen {
                GeometryReader { area in
                    let below = room - area.size.height - 12
                    // The page has free canvas above the capsule. The desktop panel ends just above it.
                    let above = state.floating ? area.size.height - routeHeight : ceiling + area.size.height - 48
                    let upwards = below < min(208, above)
                    PresetDropdown(state: state, limit: upwards ? above : below)
                        .fixedSize()
                        .modifier(HudSurface(floating: state.floating, radius: 15, fill: HudPalette.elevated,
                                             bridgeAbove: upwards ? 0 : gap))
                        .frame(width: area.size.width, height: area.size.height, alignment: upwards ? .bottomLeading : .topLeading)
                        .offset(x: 73, y: upwards ? -38 : area.size.height + gap)
                }
            }
        }
        .onChange(of: [state.expanded, state.presetMenuOpen]) { state.panel?.menuChanged() }
        .animation(reduced ? nil : .spring(duration: 0.26, bounce: 0.12), value: state.attachments.count)
        .animation(reduced ? nil : .spring(duration: 0.34, bounce: 0.18), value: state.awaitingText)
    }
}

struct RouteBar<Content: View>: View {
    let hovered: Bool
    var height = AgentCapsules.pageRouteHeight
    var floating = false
    var busy = false
    var poster: Double?
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 8, content: content)
            .padding(.horizontal, 14).frame(height: height)
            .modifier(HudSurface(floating: floating, radius: height / 2,
                                 fill: hovered ? HudPalette.hover : HudPalette.surface, busy: busy, poster: poster))
            .contentShape(Capsule())
    }
}

private struct RouteCapsule: View {
    let state: AgentState
    let height: CGFloat
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let needsScope = state.target == nil && state.routing.count == 0 && !state.routing.overview.scope.folders.isEmpty
        let reselect = state.selected == nil && !state.candidates.isEmpty ? "原对话已不在范围内，请重新选择目标" : nil
        Button {
            if needsScope && !state.floating && !state.routeBusy { state.routing.presented = true }
            else { state.showCandidates() }
        } label: {
            let matching = state.routeBusy && state.target == nil
            RouteBar(hovered: hovered, height: height, floating: state.floating, busy: matching, poster: state.poster) {
                if matching {
                    CapsuleProgress(state: state)
                } else {
                    if let row = state.target {
                        RouteLabel(row: row, agent: state.routing.agents.identity(row.client))
                    } else {
                        let name = state.workspace?.agentName ?? Page.agent.title
                        let tip = state.floating ? "请在 \(name) 的「路由范围」中启用项目" : "未启用项目，点击设置路由范围"
                        let missing = state.routing.agents.isEmpty ? "请在系统设置中启用可派发的 Agent" : "找不到可用的对话，点击重新查找"
                        Text(reselect ?? (needsScope ? tip : missing)).ui(12.5, .medium, HudPalette.muted)
                            .scrollTargetFrame(reselect == nil ? "" : "agent-reselect")
                        Spacer()
                    }
                    if state.routeBusy {
                        MatchingArc(state: state, compact: true).accessibilityLabel("正在复核对话")
                    } else {
                        let emptyIcon = needsScope && !state.floating ? "folder" : "arrow.clockwise"
                        Image(systemName: state.candidates.isEmpty ? emptyIcon : "chevron.down")
                            .ui(10, .semibold, HudPalette.muted).frame(width: 12)
                            .rotationEffect(.degrees(state.expanded ? 180 : 0))
                            .animation(reduced ? nil : .easeOut(duration: 0.22), value: state.expanded)
                    }
                }
            }
        }
        .buttonStyle(.plain).focusEffectDisabled().controlID("agent-route")
        .help(state.target?.preview ?? "选择对话")
        .accessibilityLabel(state.target?.displayLabel ?? reselect ?? (state.routeBusy ? "正在匹配对话" : "选择对话"))
        .onHover { hovered = $0 }
    }
}

struct RouteLabel: View {
    let agent: AgentProfile
    let folder: String
    let destination: String
    var compact = false

    var body: some View {
        let size = compact ? 12.0 : 12.5
        HStack(spacing: 6) {
            if !compact { AgentLogo(agent: agent).padding(.trailing, 2) }
            Text(agent.name).ui(size, .semibold, HudPalette.primary).lineLimit(1).help(agent.name)
            Text("/").ui(size, .regular, HudPalette.faint)
            Text(verbatim: folder).ui(size, .medium, HudPalette.secondary)
                .lineLimit(1).frame(maxWidth: compact ? 100 : 128, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
            Text("/").ui(size, .regular, HudPalette.faint)
            Text(verbatim: destination).ui(size, .medium, HudPalette.detail).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension RouteLabel {
    init(row: RouterCandidate, agent: AgentProfile, compact: Bool = false) {
        self.init(agent: agent, folder: row.folderName, destination: row.destination, compact: compact)
    }
}

private struct CandidateDropdown: View {
    let state: AgentState

    var body: some View {
        VStack(spacing: 0) {
            ForEach(state.candidates.indices, id: \.self) { index in
                CandidateRow(state: state, item: state.candidates[index], index: index)
            }
        }
        .padding(6)
        .background { CandidateListAnchor(state: state).allowsHitTesting(false) }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { _ in state.repositionPreviewPanel() }
        .onDisappear { state.clearPreview() }
        .controlID("agent-list")
    }
}

private struct CandidateRow: View {
    let state: AgentState
    let item: RouterCandidate
    let index: Int
    @State private var hovered = false

    private var ago: String {
        let minutes = Int(-item.updatedAt.timeIntervalSinceNow / 60)
        if minutes < 1 { return "刚刚" }
        if minutes < 60 { return "\(minutes)m 前" }
        if minutes < 1440 { return "\(minutes / 60)h 前" }
        return "\(minutes / 1440) 天前"
    }

    var body: some View {
        let current = state.selected == index
        let focused = state.highlighted == index || state.previewIndex == index
        let hot = hovered || focused
        Button { state.select(index) } label: {
            HStack(alignment: .center, spacing: 10) {
                AgentLogo(agent: state.routing.agents.identity(item.client))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        RouteLabel(row: item, agent: state.routing.agents.identity(item.client), compact: true)
                        if !item.isNew && item.updatedAt != .distantPast {
                            Text("·").ui(10.5, .regular, HudPalette.faint)
                            Text(ago).ui(10.5, .regular, HudPalette.muted).fixedSize()
                        }
                    }
                    let detail = item.summaryText
                    if !item.isNew, !detail.isEmpty, detail != item.displayTopic, detail != item.lastUserQuestion {
                        Text(detail).ui(11.5, .regular, HudPalette.muted)
                            .lineLimit(1).modifier(EdgeFade()).frame(height: 16)
                    }
                }
                if current { Image(systemName: "checkmark").ui(11, .semibold, HudPalette.soft) }
                Text("\(index + 1)").ui(10.5, focused ? .semibold : .medium, focused ? HudPalette.soft : HudPalette.muted)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(minHeight: 38)
            .insetWell(radius: 11, color: current ? HudPalette.selected : hot ? HudPalette.hover : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(HudPress()).focusEffectDisabled().controlID("agent-candidate-\(index)")
        .accessibilityLabel(item.displayLabel)
        .onHover { inside in
            hovered = inside
            state.hoverCandidate(index, inside: inside)
        }
    }
}
