import SwiftUI
import WorkbenchCore

struct PresetGlyph: View {
    let icon: String

    private var ink: Color {
        switch icon {
        case "workflow": Color(nsColor: NSColor(rgb: 0x8886FA))
        case "design": Color(nsColor: NSColor(rgb: 0x46BCF4))
        case "turbo": Color(nsColor: NSColor(rgb: 0xFFAF28))
        default: HudPalette.muted
        }
    }

    var body: some View {
        Canvas { context, _ in
            let pen = StrokeStyle(lineWidth: 1.12, lineCap: .round, lineJoin: .round)
            var path = Path()
            func line(_ x: Double, _ y: Double, _ endX: Double, _ endY: Double) {
                path.move(to: CGPoint(x: x, y: y)); path.addLine(to: CGPoint(x: endX, y: endY))
            }
            switch icon {
            case "workflow":
                path.addEllipse(in: CGRect(x: 1.1, y: 0.9, width: 3.1, height: 3.1))
                line(2.65, 4, 2.65, 8.5)
                path.addQuadCurve(to: CGPoint(x: 4.65, y: 10.5), control: CGPoint(x: 2.65, y: 10.5))
                path.addLine(to: CGPoint(x: 7.1, y: 10.5)); line(5.6, 9, 7.1, 10.5); path.addLine(to: CGPoint(x: 5.6, y: 12))
                context.stroke(path, with: .color(ink), style: pen)
                context.translateBy(x: 13, y: 13); context.scaleBy(x: -1, y: -1)
            case "design":
                for v in [2.4, 10.6] { line(v, 0.8, v, 12.2); line(0.8, v, 12.2, v) }
                var star = Path()
                star.move(to: CGPoint(x: 6.5, y: 3.65))
                star.addQuadCurve(to: CGPoint(x: 9.35, y: 6.5), control: CGPoint(x: 6.9, y: 6.1))
                star.addQuadCurve(to: CGPoint(x: 6.5, y: 9.35), control: CGPoint(x: 6.9, y: 6.9))
                star.addQuadCurve(to: CGPoint(x: 3.65, y: 6.5), control: CGPoint(x: 6.1, y: 6.9))
                star.addQuadCurve(to: CGPoint(x: 6.5, y: 3.65), control: CGPoint(x: 6.1, y: 6.1))
                context.fill(star, with: .color(ink))
            case "turbo":
                line(8.15, 0.6, 1.86, 7.56); path.addLine(to: CGPoint(x: 6.17, y: 7.56))
                path.addLine(to: CGPoint(x: 4.88, y: 12.4)); path.addLine(to: CGPoint(x: 11.14, y: 5.44))
                path.addLine(to: CGPoint(x: 6.83, y: 5.44)); path.closeSubpath()
            default:
                line(1.2, 6.5, 11.8, 6.5); line(8.3, 3, 11.8, 6.5); path.addLine(to: CGPoint(x: 8.3, y: 10))
            }
            context.stroke(path, with: .color(ink), style: pen)
        }
        .frame(width: 13, height: 13).accessibilityHidden(true)
    }
}

private extension RouterPreset {
    @MainActor func preview(_ state: AgentState?) -> String {
        let agent = state?.routing.agents.first { $0.adapter == .codex && $0.dispatchCommand.isEmpty }
        let label = agent.flatMap { agent in speedLabel.map { " · " + agent.name + " 新对话启用 " + $0 } } ?? ""
        return name + "（" + scopeLabel + "）" + label + "\n" + suffix
    }
}

struct PresetLabel: View {
    var name: String?
    var icon: String?
    var tint = HudPalette.muted
    var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        HStack(spacing: 5) {
            if let icon { PresetGlyph(icon: icon) }
            Text(name ?? "无预设后缀").ui(11.5, .medium, tint).lineLimit(1)
            Image(systemName: "chevron.down").ui(8.5, .semibold, tint)
                .rotationEffect(.degrees(expanded ? 180 : 0))
                .animation(reduced ? nil : .easeOut(duration: 0.18), value: expanded)
        }
        .padding(.horizontal, 8).frame(height: 24)
    }
}

struct PresetTrigger: View {
    let state: AgentState?
    let coordinator: CoordinatorState?
    @State private var open = false
    @State private var hovered = false

    init(state: AgentState) { self.state = state; coordinator = nil }
    init(coordinator: CoordinatorState) { state = nil; self.coordinator = coordinator }

    var body: some View {
        let light = coordinator != nil
        let preset = coordinator?.activePreset ?? state?.activePreset
        let issue = state?.presetIssue ?? ""
        let expanded = light ? open : (state?.presetMenuOpen == true)
        let active = hovered || expanded
        let tint: Color = if light {
            preset != nil ? Theme.merged : (active ? Theme.ink : Theme.control)
        } else {
            preset == nil ? HudPalette.muted : preset?.speedLabel == nil ? HudPalette.soft : HudPalette.warning
        }
        let fill: Color = light
            ? (expanded ? Theme.selection : hovered ? Theme.pill : .clear)
            : (active ? HudPalette.hover : .clear)
        Button {
            if light { open.toggle() } else { state?.togglePresets() }
        } label: {
            PresetLabel(name: preset?.name ?? (issue.isEmpty ? nil : "检查预设"),
                        icon: light ? preset?.icon : nil, tint: tint, expanded: expanded)
                .frame(height: light ? 26 : 24)
                .insetWell(radius: 7, color: fill).contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().controlID("agent-preset")
        .onHover { hovered = $0 }
        .help(preset?.preview(state) ?? (issue.isEmpty ? "选择发送时要追加的预设" : issue))
        .background {
            if light, open, let coordinator {
                PresetAnchorOverlay(coordinator: coordinator) { open = false }
            }
        }
    }
}

private struct PresetAnchorOverlay: View {
    let coordinator: CoordinatorState
    let close: () -> Void

    var body: some View {
        let list = PresetDropdown(coordinator: coordinator, close: close)
        SelectAnchor(width: 316, panelHeight: list.lightPanelHeight, close: close) {
            list.background(Theme.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

struct PresetDropdown: View {
    let presets: [RouterPreset]
    let available: [RouterPreset]?
    let selectedID: String?
    let issue: String
    let showEdit: Bool
    let width, limit: CGFloat
    let light: Bool
    let agentState: AgentState?
    let select: (String?) -> Void
    let edit: () -> Void
    @State private var editHover = false

    init(state: AgentState, limit: CGFloat) {
        presets = state.presets; available = state.availablePresets; selectedID = state.selectedPresetID
        issue = state.presetIssue; showEdit = state.workspace != nil || state.profile != nil
        width = state.floating ? 344 : 350; self.limit = limit; light = false; agentState = state
        select = { state.selectPreset($0) }; edit = { state.editPresets() }
    }

    init(coordinator: CoordinatorState, close: @escaping () -> Void) {
        presets = coordinator.presets; available = nil; selectedID = coordinator.selectedPresetID
        issue = ""; showEdit = true
        width = 316; limit = 290; light = true; agentState = nil
        select = { close(); coordinator.selectPreset($0) }
        edit = { close(); coordinator.editPresets() }
    }

    var lightPanelHeight: CGFloat {
        CGFloat(min(6, presets.count + 1)) * PresetRow.height + 30 + 16
    }

    var body: some View {
        let inset: CGFloat = light ? 6 : 5
        let editHeight: CGFloat = light ? 30 : 29
        let footer = showEdit ? (light ? 4 + editHeight : 2 + Theme.pixel + editHeight) : 0
        let availableHeight = min(270, limit) - inset * 2 - footer
        let rows = VStack(spacing: light ? 2 : 0) {
            ForEach(presets) { item in
                PresetRow(item: item, selected: item.id == selectedID,
                          enabled: available?.contains(item) ?? true, light: light,
                          agentState: agentState) { select(item.id) }
            }
            PresetRow(item: nil, selected: selectedID == nil, enabled: true, light: light,
                      agentState: agentState) { select(nil) }
        }
        VStack(alignment: .leading, spacing: light ? 4 : 0) {
            if CGFloat(presets.count + 1) * PresetRow.height > availableHeight {
                ScrollView { rows }.scrollBounceBehavior(.basedOnSize).frame(height: availableHeight)
            } else { rows }
            if showEdit {
                if !light { Hairline(color: Color.white.opacity(0.06)).padding(.top, 2) }
                Button(action: edit) {
                    HStack(spacing: 6) {
                        Text(issue.isEmpty ? "在系统设置中编辑预设" : issue)
                            .ui(11.5, .medium, editColor)
                        Image(systemName: "arrow.up.right").ui(10, .semibold, light ? (editHover ? Theme.ink : Theme.control) : HudPalette.soft)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).frame(height: editHeight)
                    .insetWell(radius: 8, color: light ? (editHover ? Theme.pill : Theme.inset) : .clear)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).focusEffectDisabled().controlID("agent-preset-edit").onHover($editHover)
            }
        }
        .padding(inset).frame(width: width).controlID("agent-preset-list")
    }

    private var editColor: Color {
        if !issue.isEmpty { return light ? Theme.waiting : HudPalette.warning }
        return light ? (editHover ? Theme.ink : Theme.control) : HudPalette.soft
    }
}

private struct PresetRow: View {
    static let height: CGFloat = 44
    let item: RouterPreset?
    let selected, enabled, light: Bool
    let agentState: AgentState?
    let choose: () -> Void
    @State private var hovered = false

    var body: some View {
        let summary = item?.summary ?? "仅发送整理后的正文，不追加后缀"
        let hint = item.map { preset in
            enabled ? preset.preview(agentState) : "仅适用于 \(preset.folderMatch.joined(separator: " / ")) 目录，切换到对应目录后可选"
        } ?? summary
        let fill: Color = light
            ? (selected ? Theme.pill : enabled && hovered ? Theme.inset : .clear)
            : (selected ? HudPalette.selected : enabled && hovered ? HudPalette.hover : .clear)
        Button(action: choose) {
            HStack(alignment: .center, spacing: 7) {
                Image(systemName: "checkmark").ui(11, .semibold, light ? Theme.ink : HudPalette.soft)
                    .frame(width: 12, height: 17).opacity(selected ? 1 : 0)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        if let item { PresetGlyph(icon: item.icon) }
                        else if !light { PresetGlyph(icon: "none") }
                        Text(item?.name ?? "无预设后缀").ui(12.5, .semibold, light ? Theme.ink : HudPalette.primary).lineLimit(1)
                        if let item {
                            let speed = enabled ? item.speedLabel : nil
                            let fast = speed != nil
                            let tagColor = light ? (fast ? Theme.merged : Theme.muted) : (fast ? HudPalette.warning : HudPalette.muted)
                            let tagBg = light ? Theme.pill : (fast ? HudPalette.warning.opacity(0.16) : Color.white.opacity(0.07))
                            Text(speed ?? item.scopeLabel).ui(10, .medium, tagColor).lineLimit(1)
                                .padding(.horizontal, 6).padding(.vertical, 2).background(tagBg, in: Capsule())
                        }
                    }
                    if !summary.isEmpty {
                        Text(summary).ui(11, .regular, light ? Theme.muted : HudPalette.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9).frame(maxWidth: .infinity).frame(height: Self.height)
            .insetWell(radius: light ? 8 : 9, color: fill).contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().controlID("agent-preset-" + (item?.id ?? "none"))
        .disabled(!enabled).opacity(enabled ? 1 : 0.46)
        .accessibilityValue(selected ? "已选" : "").help(hint).onHover { hovered = $0 }
    }
}
