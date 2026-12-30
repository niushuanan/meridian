import SwiftUI
import WorkbenchCore

struct AgentCapsules: View {
    let state: AgentState
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(spacing: state.floating ? 8 : 10) {
            RouteCapsule(state: state)
                .overlay(alignment: .top) {
                    if state.expanded {
                        CandidateDropdown(state: state)
                            .fixedSize(horizontal: false, vertical: true)
                            .offset(y: state.floating ? 46 : 48)
                            .transition(reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                    }
                }
                .zIndex(20)
            PromptCapsule(state: state)
                .opacity(state.expanded ? 0.42 : 1)
                .allowsHitTesting(!state.expanded)
                .accessibilityHidden(state.expanded)
        }
        .frame(width: state.floating ? 448 : 480)
        .animation(reduced ? nil : .spring(duration: 0.24, bounce: 0.14), value: state.expanded)
        .animation(reduced ? nil : .spring(duration: 0.26, bounce: 0.12), value: state.attachments.count)
        .animation(reduced ? nil : .spring(duration: 0.34, bounce: 0.18), value: state.awaitingText)
    }
}

private struct RouteCapsule: View {
    let state: AgentState
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let height: CGFloat = state.floating ? 40 : 42
        let needsScope = state.target == nil && state.routing.count == 0 && !state.routing.overview.scope.folders.isEmpty
        Button {
            if needsScope && !state.floating && !state.routeBusy { state.routing.presented = true }
            else { state.showCandidates() }
        } label: {
            HStack(spacing: 8) {
                if state.routeBusy && state.target == nil {
                    CapsuleProgress(state: state)
                } else {
                    if let row = state.target {
                        ClientMark(client: row.client)
                        RouteLabel(row: row, compact: false)
                        if row.isNew { Spacer(minLength: 0) }
                        else {
                            Text("-").ui(12.5, .regular, HudPalette.faint)
                            Text(row.summaryText).ui(12.5, .regular, HudPalette.detail)
                                .lineLimit(1).modifier(EdgeFade()).frame(height: 19)
                        }
                    } else {
                        let tip = state.floating ? "请在助手页的「路由范围」中启用项目" : "未启用项目，点击设置路由范围"
                        Text(needsScope ? tip : "找不到可用的对话，点击重新查找").ui(12.5, .medium, HudPalette.muted)
                        Spacer()
                    }
                    if state.routeBusy {
                        MatchingArc(state: state, compact: true).accessibilityLabel("正在复核对话")
                    } else {
                        let emptyIcon = needsScope && !state.floating ? "folder" : "arrow.clockwise"
                        Image(systemName: state.target == nil ? emptyIcon : "chevron.down")
                            .ui(10, .semibold, HudPalette.muted).frame(width: 12)
                            .rotationEffect(.degrees(state.expanded ? 180 : 0))
                            .animation(reduced ? nil : .easeOut(duration: 0.22), value: state.expanded)
                    }
                }
            }
            .padding(.horizontal, 14).frame(height: height)
            .modifier(HudSurface(floating: state.floating, radius: height / 2,
                                 fill: hovered ? HudPalette.hover : HudPalette.surface,
                                 busy: state.routeBusy && state.target == nil, poster: state.poster))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).focusEffectDisabled().controlID("agent-route")
        .help(state.target?.fullSummary ?? "选择对话")
        .accessibilityLabel(state.target?.displayLabel ?? (state.routeBusy ? "正在匹配对话" : "选择对话"))
        .onHover { hovered = $0 }
    }
}

private struct RouteLabel: View {
    let row: RouterCandidate
    let compact: Bool

    var body: some View {
        HStack(spacing: 6) {
            let size = compact ? 12.0 : 12.5
            Text(row.client.name).ui(size, .semibold, HudPalette.primary).fixedSize()
            Text("/").ui(size, .regular, HudPalette.faint)
            Text(row.folderName).ui(size, .medium, HudPalette.secondary)
                .lineLimit(1).frame(maxWidth: 140, alignment: .leading).fixedSize(horizontal: true, vertical: false)
            if row.isNew {
                Text("/").ui(size, .regular, HudPalette.faint)
                Text("新对话").ui(11, .medium, HudPalette.soft)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .insetWell(radius: 6, color: HudPalette.accent.opacity(0.18))
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct CandidateDropdown: View {
    let state: AgentState

    var body: some View {
        VStack(spacing: 3) {
            ForEach(state.candidates.indices, id: \.self) { index in
                CandidateRow(state: state, item: state.candidates[index], index: index)
            }
        }
        .padding(6)
        .modifier(HudSurface(floating: state.floating, radius: 16, fill: HudPalette.elevated, edge: Color.white.opacity(0.16)))
        .controlID("agent-list")
    }
}

private struct CandidateRow: View {
    let state: AgentState
    let item: RouterCandidate
    let index: Int

    private var ago: String {
        let minutes = Int(-item.updatedAt.timeIntervalSinceNow / 60)
        if minutes < 1 { return "刚刚" }
        if minutes < 60 { return "\(minutes)m 前" }
        if minutes < 1440 { return "\(minutes / 60)h 前" }
        return "\(minutes / 1440) 天前"
    }

    var body: some View {
        let current = state.selected == index
        let hot = state.highlighted == index
        Button { state.select(index) } label: {
            HStack(alignment: .center, spacing: 10) {
                ClientMark(client: item.client)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        RouteLabel(row: item, compact: true)
                        if !item.isNew && item.updatedAt != .distantPast {
                            Text("·").ui(10.5, .regular, HudPalette.faint)
                            Text(ago).ui(10.5, .regular, HudPalette.muted)
                        }
                    }
                    Text(item.isNew ? "在此项目新开一段独立对话" : item.summaryText)
                        .ui(11.5, .regular, HudPalette.muted).lineLimit(1).modifier(EdgeFade()).frame(height: 16)
                }
                if current { Image(systemName: "checkmark").ui(11, .semibold, HudPalette.soft) }
                Text("\(index + 1)").ui(10.5, .medium, HudPalette.muted)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(minHeight: 46)
            .insetWell(radius: 11, color: current ? HudPalette.selected : hot ? HudPalette.hover : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().controlID("agent-candidate-\(index)")
        .help(item.fullSummary)
        .onHover { enter in
            if enter { state.highlighted = index }
            else if hot { state.highlighted = nil }
        }
    }
}
