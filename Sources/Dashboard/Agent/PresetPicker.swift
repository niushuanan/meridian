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
    var preview: String {
        let label = speedLabel.map { " · Codex 新对话启用 " + $0 } ?? ""
        return name + "（" + scopeLabel + "）" + label + "\n" + suffix
    }
}

struct PresetTrigger: View {
    let state: AgentState
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let preset = state.activePreset
        let active = hovered || state.presetMenuOpen
        let tint = preset == nil ? HudPalette.muted : preset?.speedLabel == nil ? HudPalette.soft : HudPalette.warning
        Button(action: state.togglePresets) {
            HStack(spacing: 5) {
                PresetGlyph(icon: preset?.icon ?? "none")
                Text(preset?.name ?? (state.presetIssue.isEmpty ? "无预设后缀" : "检查预设"))
                    .ui(11.5, .medium, tint).lineLimit(1)
                Image(systemName: "chevron.down").ui(8.5, .semibold, tint)
                    .rotationEffect(.degrees(state.presetMenuOpen ? 180 : 0))
                    .animation(reduced ? nil : .easeOut(duration: 0.18), value: state.presetMenuOpen)
            }
            .padding(.horizontal, 8).frame(height: 24)
            .insetWell(radius: 7, color: tint.opacity(active ? 0.23 : 0.13))
            .hairline(radius: 7, color: tint.opacity(preset == nil ? 0 : active ? 0.42 : 0.28))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().controlID("agent-preset")
        .onHover { hovered = $0 }
        .help(preset?.preview ?? (state.presetIssue.isEmpty ? "选择发送时要追加的预设" : state.presetIssue))
    }
}

struct PresetDropdown: View {
    let state: AgentState
    let limit: CGFloat

    var body: some View {
        let availablePresets = state.availablePresets
        let count = CGFloat(state.presets.count + 1)
        let inset: CGFloat = 5
        let editHeight: CGFloat = 29
        let footer = state.presetStore.file == nil ? 0 : 2 + Theme.pixel + editHeight
        let available = min(270, limit) - inset * 2 - footer
        let height = min(46, max(38, floor(available / count)))
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(state.presets) { item in
                        PresetRow(item: item, state: state, enabled: availablePresets.contains(item))
                            .frame(height: height)
                    }
                    PresetRow(item: nil, state: state, enabled: true).frame(height: height)
                }
            }
            .scrollBounceBehavior(.basedOnSize).frame(height: min(available, count * height))
            if state.presetStore.file != nil {
                Rectangle().fill(HudPalette.rim).frame(height: Theme.pixel).padding(.top, 2)
                Button(action: state.openPresetsFile) {
                    HStack(spacing: 6) {
                        Text(state.presetIssue.isEmpty ? "编辑预设配置 (presets.json)" : state.presetIssue)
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
        .modifier(HudSurface(floating: state.floating, radius: 15, fill: HudPalette.elevated, edge: Color.white.opacity(0.14)))
        .controlID("agent-preset-list")
    }
}

private struct PresetRow: View {
    let item: RouterPreset?
    let state: AgentState
    let enabled: Bool
    @State private var hovered = false

    var body: some View {
        let selected = item?.id == state.selectedPresetID
        let summary = item?.summary ?? "仅发送整理后的正文，不追加后缀"
        let hint = item.map { preset in
            enabled ? preset.preview : "仅适用于 \(preset.folderMatch.joined(separator: " / ")) 目录，切换到对应目录后可选"
        } ?? summary
        Button { state.selectPreset(item?.id) } label: {
            HStack(alignment: .top, spacing: 7) {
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
                                .background(fast ? HudPalette.warning.opacity(0.16) : Color.white.opacity(0.045), in: Capsule())
                                .overlay { Capsule().strokeBorder(fast ? HudPalette.warning.opacity(0.34) : HudPalette.rim,
                                                                  lineWidth: Theme.pixel) }
                        }
                    }
                    if !summary.isEmpty {
                        Text(summary).ui(11, .regular, HudPalette.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9).frame(maxWidth: .infinity, maxHeight: .infinity)
            .insetWell(radius: 9, color: enabled && hovered ? HudPalette.hover : selected ? HudPalette.selected : .clear)
            .hairline(radius: 9, color: selected ? HudPalette.soft.opacity(0.22) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress()).focusEffectDisabled().controlID("agent-preset-" + (item?.id ?? "none"))
        .disabled(!enabled)
        .accessibilityValue(selected ? "已选" : "").help(hint)
        .onHover { hovered = $0 }
    }

    // PlainButtonStyle would dim the disabled label a second time.
    private struct RowPress: ButtonStyle {
        @Environment(\.isEnabled) private var enabled

        func makeBody(configuration: Configuration) -> some View {
            let opacity = configuration.isPressed ? 0.75 : 1
            configuration.label.opacity(enabled ? opacity : 0.46)
        }
    }
}
