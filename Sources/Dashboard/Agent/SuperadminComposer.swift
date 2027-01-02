import SwiftUI
import Observation
import Instrument
import MenuPanel
import WorkbenchCore

@MainActor @Observable final class StreamBuffer {
    var text = ""
    var trace: CoordinatorTrace?
    @ObservationIgnored private var pending = ""
    @ObservationIgnored private var flushTask: Task<Void, Never>?

    func append(_ chunk: String) {
        guard !chunk.isEmpty else { return }
        pending += chunk
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
            self?.flushNow()
        }
    }

    func flushNow() {
        flushTask?.cancel(); flushTask = nil
        guard !pending.isEmpty else { return }
        text += pending
        pending = ""
    }

    func reset() {
        flushTask?.cancel(); flushTask = nil
        pending = ""
        if !text.isEmpty { text = "" }
        if trace != nil { trace = nil }
    }
}

struct SuperadminComposer: View {
    let model: Workspace
    let coordinator: CoordinatorState
    let compact: Bool
    let maxWidth, horizontalInset: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var agent: AgentState { model.agent }
    private var isListening: Bool { !agent.floating && agent.stage == .listening }
    private var isTranscribing: Bool { !agent.floating && agent.awaitingText }
    private var capturing: Bool { !agent.floating && (agent.windowCapture != nil || coordinator.awaitingCapture) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let quoted = coordinator.quoted { quotedBar(quoted) }
            if !coordinator.attachments.isEmpty || capturing {
                AttachmentStrip(files: coordinator.attachments, capturing: capturing, locked: false, light: true,
                                open: coordinator.openAttachment, remove: coordinator.removeAttachment)
            }
            if isListening { listeningRow }
            else if isTranscribing { transcribingRow }
            else { editorRow }
            if !coordinator.issue.isEmpty { issueRow }
            footerRow
        }
        .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 10)
        .frame(minHeight: 86)
        .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            if coordinator.dragging {
                Text("松开以添加图片或文件").ui(12.5, .medium, Theme.ink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .insetWell(radius: 18, color: Theme.inset.opacity(0.95)).allowsHitTesting(false)
            }
        }
        .frame(maxWidth: maxWidth).padding(.horizontal, horizontalInset).padding(.top, 8).padding(.bottom, 16)
        .frame(maxWidth: .infinity).controlID("superadmin-composer")
    }

    private func quotedBar(_ quoted: CoordinatorState.Quote) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrowshape.turn.up.left").ui(11, .semibold, WorkState.needsYou.ink)
            VStack(alignment: .leading, spacing: 1) {
                Text(quoted.project.isEmpty ? quoted.title : "\(quoted.project) · \(quoted.title)").ui(12, .semibold, Theme.ink).lineLimit(1)
                if !quoted.ask.isEmpty { Text(quoted.ask).ui(11.5, .regular, Theme.control).lineLimit(1) }
            }
            Spacer(minLength: 4)
            Button(action: coordinator.clearQuote) {
                Image(systemName: "xmark").ui(10, .semibold, Theme.muted).frame(width: 20, height: 20).contentShape(Rectangle())
            }.buttonStyle(.plain).focusEffectDisabled().controlID("composer-quote-clear").accessibilityLabel("取消引用")
        }.padding(.horizontal, 10).padding(.vertical, 6).insetWell(radius: 8, color: Theme.inset).controlID("composer-quote")
    }

    private var editorRow: some View {
        PromptEditor(draft: .init(
            text: coordinator.draft, locked: false, streaming: !agent.floating && agent.streaming,
            focusRequested: coordinator.focusRequested,
            change: { coordinator.draft = $0; coordinator.issue = "" },
            send: { coordinator.send() }, paste: { coordinator.attach($0) },
            focusChange: { coordinator.editing = $0 }, clearFocusRequest: { coordinator.focusRequested = false },
            attachEditor: { coordinator.editor = $0 }
        ))
        .overlay(alignment: .topLeading) {
            if coordinator.draft.isEmpty {
                Text("直接说想法、查进展，或派给并行 Agent…")
                    .ui(13.5, .regular, Theme.muted.opacity(0.68))
                    .padding(.leading, 2)
                    .allowsHitTesting(false)
            }
        }.controlID("agent-editor")
    }

    private var listeningRow: some View {
        HStack(spacing: 10) {
            VoiceBars(state: agent, listening: true, light: true)
            Text(String(format: "正在聆听 · %.1fs", agent.recordingSeconds)).ui(13, .medium, Theme.ink).fixedSize()
            Spacer(minLength: 4)
            if !compact { Text("直接打字可接管").ui(11.5, .regular, Theme.muted).fixedSize() }
            ActionButton("结束口述", kind: .primary, tint: Theme.merged, height: 26) { agent.stopListening() }
                .controlID("composer-voice-stop")
        }.frame(minHeight: 28).controlID("composer-listening")
    }

    private var transcribingRow: some View {
        HStack(spacing: 10) {
            VoiceBars(state: agent, listening: false, light: true)
            Text("正在转写整理…").ui(13, .medium, Theme.ink2)
            Spacer(minLength: 4)
            ActionButton("取消", kind: .ghost, height: 24) { agent.interrupt() }
        }.frame(minHeight: 28)
    }

    @ViewBuilder private var issueRow: some View {
        let label = Text(coordinator.issue).ui(11.5, .medium, Theme.failed)
            .lineLimit(2).fixedSize(horizontal: false, vertical: true).controlID("agent-issue")
        if coordinator.needsMicrophone {
            Button {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
            } label: { label }.buttonStyle(.plain).focusEffectDisabled()
        } else { label }
    }

    private var footerRow: some View {
        HStack(spacing: 4) {
            ComposerTool(symbol: "paperclip", label: "添加附件", action: coordinator.chooseFiles).controlID("composer-attach")
            ComposerTool(symbol: "camera", label: "截取窗口  \(agent.recorder.captureBinding.label)",
                         active: capturing, disabled: capturing, action: coordinator.captureWindow).controlID("agent-capture")
            PresetTrigger(coordinator: coordinator)
            if coordinator.savingFiles { Text("正在添加").ui(11, .medium, Theme.muted).fixedSize() }
            else if !coordinator.attachments.isEmpty { Text("\(coordinator.attachments.count) 个附件").ui(11, .regular, Theme.muted).fixedSize() }
            Spacer(minLength: 4)
            if !compact { Text("⇧↩ 换行").ui(11, .regular, Theme.muted.opacity(0.68)).fixedSize().padding(.trailing, 4) }
            ComposerTool(symbol: "mic", label: isListening ? "结束口述" : "语音口述",
                         active: isListening, accent: isListening ? Theme.merged : nil, action: coordinator.toggleVoice).controlID("composer-mic")
            sendButton
        }.padding(.leading, -5).frame(height: 30)
    }

    private var sendButton: some View {
        let stopping = coordinator.streaming && !coordinator.canSend
        let ready = stopping || coordinator.canSend
        return Button { if stopping { coordinator.stopTurn() } else { coordinator.send() } } label: {
            Image(systemName: stopping ? "stop.fill" : "arrow.up")
                .ui(stopping ? 10 : 12, .semibold, ready ? Theme.canvas : Theme.faint)
                .frame(width: 28, height: 28).background(ready ? Theme.ink : Theme.pill, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).focusEffectDisabled().disabled(!ready)
        .animation(reduced ? nil : .easeOut(duration: 0.14), value: ready)
        .controlID("agent-send").accessibilityLabel(stopping ? "停止生成" : (coordinator.streaming ? "追加指令" : "发送消息"))
        .help(stopping ? "停止生成" : "发送 ↩")
    }
}

private struct ComposerTool: View {
    let symbol, label: String
    var active = false, disabled = false
    var accent: Color?
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        let color = accent ?? (active || hovered ? Theme.ink : Theme.control)
        Button(action: action) {
            Image(systemName: symbol).ui(13.5, .medium, color).frame(width: 28, height: 28)
                .insetWell(radius: 8, color: active || hovered ? Theme.pill : .clear).contentShape(Rectangle())
        }.buttonStyle(.plain).focusEffectDisabled().disabled(disabled).opacity(disabled ? 0.5 : 1)
            .onHover($hovered).accessibilityLabel(label).help(label)
    }
}
