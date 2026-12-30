import SwiftUI
import Instrument
import WorkbenchCore

struct PromptCapsule: View {
    let state: AgentState
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var recoil = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !state.attachments.isEmpty { AttachmentStrip(state: state) }
            if state.awaitingText {
                BusyLine(text: "正在整理提示词")
                if !state.preview.isEmpty {
                    Text(state.preview).ui(11.5, .regular, HudPalette.muted)
                        .lineLimit(1).modifier(EdgeFade()).frame(height: 16)
                }
            } else {
                PromptEditor(state: state)
                    .overlay(alignment: .topLeading) {
                        if state.prompt.isEmpty && !state.editing {
                            Text("输入提示词").ui(13.5, .regular, HudPalette.muted).allowsHitTesting(false)
                        }
                    }
                    .controlID("agent-editor")
                if !state.issue.isEmpty { issueLine.controlID("agent-issue") }
                footer
            }
        }
        .padding(.horizontal, 15).padding(.vertical, 11)
        .frame(minHeight: state.awaitingText ? 56 : state.floating ? 62 : 68)
        .modifier(HudSurface(floating: state.floating, radius: 18, busy: state.awaitingText,
                             active: state.dragging || state.editing))
        .overlay {
            if state.dragging {
                Text("松开以添加图片或文件").ui(12, .medium, HudPalette.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .insetWell(radius: 18, color: HudPalette.surface.opacity(0.9)).allowsHitTesting(false)
            }
        }
        .background {
            if state.presetMenuOpen {
                Color.clear.contentShape(Rectangle()).onTapGesture { state.presetMenuOpen = false }
            }
        }
        .offset(x: recoil ? -4 : 0)
        .onChange(of: state.retry) { _, retry in
            if retry && !reduced {
                recoil = true
                withAnimation(.interpolatingSpring(stiffness: 560, damping: 12)) { recoil = false }
            }
        }
    }

    @ViewBuilder private var issueLine: some View {
        let message = Text(state.issue).ui(11.5, .medium, HudPalette.warning)
            .lineLimit(1).modifier(EdgeFade()).frame(height: 16)
            .help([state.issue, state.pending?.reference ?? ""].joined(separator: "\n"))
        if state.needsMicrophone {
            Button {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
            } label: { message }
            .buttonStyle(.plain).focusEffectDisabled()
        } else { message }
    }

    private var footer: some View {
        HStack(spacing: 5) {
            if state.stage == .dispatched {
                if state.flight.receipt?.taskID.isEmpty == true {
                    Text("任务卡未保存").ui(11.5, .medium, HudPalette.warning)
                }
            } else {
                PromptTool(symbol: "paperclip", label: "添加附件", action: state.chooseFiles)
                PromptTool(symbol: "mic", label: "继续口述", action: state.listen)
                PresetTrigger(state: state)
                if state.savingFiles { Text("正在添加").ui(11, .medium, HudPalette.muted) }
                else if !state.attachments.isEmpty {
                    Text("\(state.attachments.count) 个附件").ui(11, .regular, HudPalette.muted)
                }
            }
            Spacer(minLength: 2)
            if state.editing && state.issue.isEmpty { Text("⇧↩ 换行").ui(10.5, .regular, HudPalette.muted) }
            SendAction(state: state)
        }.frame(height: 24)
    }
}

private struct PromptTool: View {
    let symbol, label: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).ui(13, .medium, hovered ? HudPalette.primary : HudPalette.muted)
                .frame(width: 24, height: 24)
                .insetWell(radius: 6, color: hovered ? HudPalette.hover : .clear).contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().onHover { hovered = $0 }
        .accessibilityLabel(label).help(label)
    }
}

private struct SendAction: View {
    let state: AgentState
    @State private var hovered = false

    private var label: String {
        if state.stage == .dispatched { return state.flight.receipt?.queued == true ? "已排队" : "✓ 已发出" }
        if state.sending { return "正在派发" }
        if let pending = state.pending { return pending.canCheck ? "再查回执 ↩" : "待核对" }
        if state.retry { return "重试 ↩" }
        if state.routeBusy || state.locating != nil || state.promptBusy || state.savingFiles { return "等待就绪" }
        return "发送 ↩"
    }

    var body: some View {
        if case .unknown(.codex, _, let thread, _) = state.pending, let link = CodexLink(thread) {
            Button("查看对话") { NSWorkspace.shared.open(link.url) }
                .ui(11.5, .semibold, HudPalette.soft).buttonStyle(.plain).focusEffectDisabled()
        } else if state.canSend && !state.presetMenuOpen {
            Button(action: state.send) { pill.contentShape(Capsule()) }
                .buttonStyle(.plain).focusEffectDisabled().onHover { hovered = $0 }
                .controlID("agent-send")
        } else {
            pill
        }
    }

    private var pill: some View {
        let ready = state.canSend
        let color = state.stage == .dispatched ? HudPalette.success : ready ? .white : HudPalette.muted
        return Text(label).ui(11.5, .semibold, color)
            .padding(.horizontal, 10).frame(height: 24)
            .background(ready ? (hovered ? HudPalette.soft : HudPalette.accent) : HudPalette.hover, in: Capsule())
            .fixedSize()
    }
}
