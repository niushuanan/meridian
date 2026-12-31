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
                path.move(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: endX, y: endY))
            }
            switch icon {
            case "workflow":
                path.addEllipse(in: CGRect(x: 1.1, y: 0.9, width: 3.1, height: 3.1))
                line(2.65, 4, 2.65, 8.5)
                path.addQuadCurve(to: CGPoint(x: 4.65, y: 10.5), control: CGPoint(x: 2.65, y: 10.5))
                path.addLine(to: CGPoint(x: 7.1, y: 10.5))
                line(5.6, 9, 7.1, 10.5)
                path.addLine(to: CGPoint(x: 5.6, y: 12))
                context.stroke(path, with: .color(ink), style: pen)
                context.translateBy(x: 13, y: 13)
                context.scaleBy(x: -1, y: -1)
            case "design":
                for v in [2.4, 10.6] {
                    line(v, 0.8, v, 12.2)
                    line(0.8, v, 12.2, v)
                }
                var star = Path()
                star.move(to: CGPoint(x: 6.5, y: 3.65))
                star.addQuadCurve(to: CGPoint(x: 9.35, y: 6.5), control: CGPoint(x: 6.9, y: 6.1))
                star.addQuadCurve(to: CGPoint(x: 6.5, y: 9.35), control: CGPoint(x: 6.9, y: 6.9))
                star.addQuadCurve(to: CGPoint(x: 3.65, y: 6.5), control: CGPoint(x: 6.1, y: 6.9))
                star.addQuadCurve(to: CGPoint(x: 6.5, y: 3.65), control: CGPoint(x: 6.1, y: 6.1))
                context.fill(star, with: .color(ink))
            case "turbo":
                line(8.15, 0.6, 1.86, 7.56)
                path.addLine(to: CGPoint(x: 6.17, y: 7.56))
                path.addLine(to: CGPoint(x: 4.88, y: 12.4))
                path.addLine(to: CGPoint(x: 11.14, y: 5.44))
                path.addLine(to: CGPoint(x: 6.83, y: 5.44))
                path.closeSubpath()
            default:
                line(1.2, 6.5, 11.8, 6.5)
                line(8.3, 3, 11.8, 6.5)
                path.addLine(to: CGPoint(x: 8.3, y: 10))
            }
            context.stroke(path, with: .color(ink), style: pen)
        }
        .frame(width: 13, height: 13).accessibilityHidden(true)
    }
}

private extension RouterPreset {
    @MainActor func preview(_ state: AgentState) -> String {
        let agent = state.routing.agents.first { $0.adapter == .codex && $0.dispatchCommand.isEmpty }
        let label = agent.flatMap { agent in speedLabel.map { " · " + agent.name + " 新对话启用 " + $0 } } ?? ""
        return name + "（" + scopeLabel + "）" + label + "\n" + suffix
    }
}

struct PresetLabel: View {
    var name: String?
    var tint = HudPalette.muted
    var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        HStack(spacing: 5) {
            Text(name ?? "无预设后缀").ui(11.5, .medium, tint).lineLimit(1)
            Image(systemName: "chevron.down").ui(8.5, .semibold, tint)
                .rotationEffect(.degrees(expanded ? 180 : 0))
                .animation(reduced ? nil : .easeOut(duration: 0.18), value: expanded)
        }
        .padding(.horizontal, 8).frame(height: 24)
    }
}

struct PresetTrigger: View {
    let state: AgentState
    @State private var hovered = false

    var body: some View {
        let preset = state.activePreset
        let active = hovered || state.presetMenuOpen
        let tint = preset == nil ? HudPalette.muted : preset?.speedLabel == nil ? HudPalette.soft : HudPalette.warning
        Button(action: state.togglePresets) {
            PresetLabel(name: preset?.name ?? (state.presetIssue.isEmpty ? nil : "检查预设"),
                        tint: tint, expanded: state.presetMenuOpen)
                .insetWell(radius: 7, color: active ? HudPalette.hover : .clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().controlID("agent-preset")
        .onHover { hovered = $0 }
        .help(preset?.preview(state) ?? (state.presetIssue.isEmpty ? "选择发送时要追加的预设" : state.presetIssue))
    }
}

struct PresetDropdown: View {
    let state: AgentState
    let limit: CGFloat

    var body: some View {
        let availablePresets = state.availablePresets
        let inset: CGFloat = 5
        let editHeight: CGFloat = 29
        let footer = state.workspace == nil && state.profile == nil ? 0 : 2 + Theme.pixel + editHeight
        let available = min(270, limit) - inset * 2 - footer
        let rows = VStack(spacing: 0) {
            ForEach(state.presets) { item in
                PresetRow(item: item, state: state, enabled: availablePresets.contains(item))
            }
            PresetRow(item: nil, state: state, enabled: true)
        }
        VStack(alignment: .leading, spacing: 0) {
            if CGFloat(state.presets.count + 1) * PresetRow.height > available {
                ScrollView { rows }.scrollBounceBehavior(.basedOnSize).frame(height: available)
            } else { rows }
            if state.workspace != nil || state.profile != nil {
                Hairline(color: Color.white.opacity(0.06)).padding(.top, 2)
                Button(action: state.editPresets) {
                    HStack(spacing: 6) {
                        Text(state.presetIssue.isEmpty ? "在系统设置中编辑预设" : state.presetIssue)
                            .ui(11.5, .medium, state.presetIssue.isEmpty ? HudPalette.soft : HudPalette.warning)
                        Image(systemName: "arrow.up.right").ui(10, .semibold, HudPalette.soft)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).frame(height: editHeight).contentShape(Rectangle())
                }
                .buttonStyle(.plain).focusEffectDisabled().controlID("agent-preset-edit")
            }
        }
        .padding(inset).frame(width: state.floating ? 344 : 350)
        .controlID("agent-preset-list")
    }
}

private struct PresetRow: View {
    static let height: CGFloat = 44
    let item: RouterPreset?
    let state: AgentState
    let enabled: Bool
    @State private var hovered = false

    var body: some View {
        let selected = item?.id == state.selectedPresetID
        let summary = item?.summary ?? "仅发送整理后的正文，不追加后缀"
        let hint = item.map { preset in
            enabled ? preset.preview(state) : "仅适用于 \(preset.folderMatch.joined(separator: " / ")) 目录，切换到对应目录后可选"
        } ?? summary
        Button { state.selectPreset(item?.id) } label: {
            HStack(alignment: .center, spacing: 7) {
                Image(systemName: "checkmark").ui(11, .semibold, HudPalette.soft)
                    .frame(width: 12, height: 17).opacity(selected ? 1 : 0)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        PresetGlyph(icon: item?.icon ?? "none")
                        Text(item?.name ?? "无预设后缀").ui(12.5, .semibold, HudPalette.primary).lineLimit(1)
                        if let item {
                            let speed = enabled ? item.speedLabel : nil
                            let fast = speed != nil
                            Text(speed ?? item.scopeLabel)
                                .ui(10, .medium, fast ? HudPalette.warning : HudPalette.muted).lineLimit(1)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(fast ? HudPalette.warning.opacity(0.16) : Color.white.opacity(0.07), in: Capsule())
                        }
                    }
                    if !summary.isEmpty {
                        Text(summary).ui(11, .regular, HudPalette.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9).frame(maxWidth: .infinity).frame(height: Self.height)
            .insetWell(radius: 9, color: selected ? HudPalette.selected : enabled && hovered ? HudPalette.hover : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(HudPress()).focusEffectDisabled().controlID("agent-preset-" + (item?.id ?? "none"))
        .disabled(!enabled).opacity(enabled ? 1 : 0.46)
        .accessibilityValue(selected ? "已选" : "").help(hint)
        .onHover { hovered = $0 }
    }
}
