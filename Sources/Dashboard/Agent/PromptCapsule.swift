import SwiftUI
import Instrument
import WorkbenchCore

struct PromptCapsule: View {
    let state: AgentState
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var recoil = false

    var body: some View {
        PromptBody(state: state) {
            if !state.attachments.isEmpty || state.windowCapture != nil { AttachmentStrip(state: state) }
            if state.awaitingText {
                CapsuleProgress(state: state, recording: true)
            } else {
                PromptEditor(state: state)
                    .overlay(alignment: .topLeading) {
                        if state.prompt.isEmpty && !state.editing {
                            Text("输入提示词").ui(13.5, .regular, HudPalette.muted).allowsHitTesting(false)
                        }
                    }
                    .controlID("agent-editor")
                if !state.issue.isEmpty { issueLine.controlID("agent-issue") }
            }
        }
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
}

// Without an editor the entire footer is passive, including the send label.
struct PromptBody<Content: View>: View {
    var state: AgentState?
    var hovered = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        let busy = state?.awaitingText == true
        VStack(alignment: .leading, spacing: 8) {
            content()
            if !busy { footer }
        }
        .padding(.horizontal, 15).padding(.vertical, 11)
        .frame(minHeight: 73)
        .modifier(HudSurface(floating: state?.floating == true, radius: 18,
                             fill: hovered ? HudPalette.hover : HudPalette.surface, busy: busy, poster: state?.poster))
    }

    private var footer: some View {
        HStack(spacing: 5) {
            PromptTool(symbol: "paperclip", label: "添加附件", action: state?.chooseFiles)
            let captureLabel = state?.recorder.captureBinding.label ?? WakeKey.captureStandard.label
            PromptTool(symbol: "camera", label: "截取窗口  \(captureLabel)", action: state?.attachWindow)
                .disabled(state?.windowCapture != nil).controlID("agent-capture")
            if let state {
                PresetTrigger(state: state)
                if state.savingFiles { Text("正在添加").ui(11, .medium, HudPalette.muted) }
                else if !state.attachments.isEmpty {
                    Text("\(state.attachments.count) 个附件").ui(11, .regular, HudPalette.muted)
                }
                Spacer(minLength: 2)
                if state.editing && state.issue.isEmpty { Text("⇧↩ 换行").ui(10.5, .regular, HudPalette.muted) }
            } else {
                PresetLabel()
                Spacer(minLength: 2)
            }
            PromptTool(symbol: "mic", label: "继续口述", action: state?.listen)
            if let state { SendAction(state: state) }
            else { SendLabel().scrollTargetFrame("agent-idle-send") }
        }.frame(height: 24)
    }
}

private struct PromptTool: View {
    let symbol, label: String
    let action: (() -> Void)?
    @State private var hovered = false

    var body: some View {
        let icon = Image(systemName: symbol).ui(13, .medium, hovered ? HudPalette.primary : HudPalette.muted)
            .frame(width: 24, height: 24)
        if let action {
            Button(action: action) {
                icon.insetWell(radius: 6, color: hovered ? HudPalette.hover : .clear).contentShape(Rectangle())
            }
            .buttonStyle(.plain).focusEffectDisabled().onHover { hovered = $0 }
            .accessibilityLabel(label).help(label)
        } else {
            icon
        }
    }
}

private struct SendLabel: View {
    var title: String?
    var ready = true
    var hovered = false
    var streaming: AgentState?

    var body: some View {
        HStack(spacing: 5) {
            if let streaming { MatchingArc(state: streaming, compact: true) }
            Text(title ?? "发送 ↩").ui(11.5, .semibold, ready ? .white : HudPalette.muted)
        }
        .padding(.horizontal, 10).frame(height: 24)
        .background(ready ? (hovered ? HudPalette.soft : HudPalette.accent) : HudPalette.hover, in: Capsule())
        .animation(.easeOut(duration: 0.16), value: ready)
        .fixedSize().contentShape(Capsule())
    }
}

private struct SendAction: View {
    let state: AgentState
    @State private var hovered = false

    private var label: String? {
        if state.sending { return "正在派发" }
        if let pending = state.pending { return pending.canCheck ? "再查回执 ↩" : "待核对" }
        if state.retry { return "重试 ↩" }
        if state.streaming { return "正在整理" }
        if state.routeBusy || state.locating != nil { return state.target == nil ? "正在匹配" : "正在复核" }
        if state.savingFiles { return "正在添加" }
        return nil
    }

    var body: some View {
        if case .unknown(let client, _, let thread, _) = state.pending,
           let agent = state.routing.agents.first(where: { $0.client == client }),
           agent.opens(WorkSource(client, thread)) {
            Button("查看对话") { state.checkConversation(WorkSource(client, thread)) }
                .ui(11.5, .semibold, HudPalette.soft).buttonStyle(.plain).focusEffectDisabled()
        } else {
            let ready = state.canSend
            Button(action: state.send) {
                SendLabel(title: label, ready: ready, hovered: hovered, streaming: state.streaming ? state : nil)
            }
            .buttonStyle(HudPress()).focusEffectDisabled().onHover { hovered = $0 }
            .disabled(!ready).allowsHitTesting(!state.presetMenuOpen)
            .controlID("agent-send")
        }
    }
}
