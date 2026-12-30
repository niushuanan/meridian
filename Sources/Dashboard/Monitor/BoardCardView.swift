import SwiftUI
import Instrument
import WorkbenchCore

struct BoardCardView: View {
    let state: BoardState
    let entry: BoardPinEntry
    let active: Bool
    let width: CGFloat
    private var pin: BoardPin { entry.pin }
    private var compact: Bool { width < 540 }
    private var inset: CGFloat { width < 390 ? 16 : compact ? 20 : 26 }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 13 : 17) {
                    heading
                    BoardLabels(entry: entry)
                    Hairline()
                    cause
                    proposal
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, inset).padding(.vertical, compact ? 16 : 21)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDisabled(!active)
            Hairline()
            Group {
                if entry.status == .unread {
                    BoardDecisionBar(state: state, pin: pin, active: active)
                } else {
                    BoardDeliveryLinks(entry: entry, interactive: active)
                }
            }
            .padding(.horizontal, inset).padding(.vertical, compact ? 14 : 17)
            .animation(nil, value: active)
        }
        .surfaceCard(radius: 16)
        .controlID(active ? "board-card" : "board-side-" + entry.id)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                Text(pin.severity.rawValue.uppercased() + "  " + pin.severity.label)
                    .ui(12, .semibold, pin.severity.tone)
                if pin.seenCount > 1 {
                    Text("累计 \(pin.seenCount) 次").ui(12, .regular, Theme.control)
                }
                if !pin.prodAction.isEmpty, entry.status == .unread {
                    Text("含线上动作").ui(11.5, .medium, Theme.waiting)
                }
                Spacer(minLength: 0)
                ActionButton("深研报告", icon: "doc.text", kind: .outline) {
                    state.dossierOpen.toggle()
                }.controlID(active ? "board-dossier" : "")
            }
            Text(pin.title).ui(compact ? 19 : 21, .semibold).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .controlID(active ? "board-title" : "")
        }
    }

    @ViewBuilder private var cause: some View {
        let evidence = pin.evidence.isEmpty ? pin.summary : pin.evidence
        VStack(alignment: .leading, spacing: 9) {
            if !evidence.isEmpty { fact("现象", evidence) }
            if !pin.origin.isEmpty, pin.origin != evidence { fact("根因", pin.origin) }
            if !pin.verificationNote.isEmpty { fact("复检", pin.verificationNote) }
        }
    }

    private func fact(_ label: String, _ body: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).ui(12.5, .medium, Theme.control).fixedSize()
            Text(body).ui(13.5, .regular, Theme.ink2).lineSpacing(4).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true).help(body)
        }
    }

    private var proposal: some View {
        let steps = pin.resolvedSteps
        return VStack(alignment: .leading, spacing: 11) {
            Text("处理方案").ui(14, .semibold)
            let layout = width >= 475 ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                                      : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            layout {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(steps.indices, id: \.self) { i in
                        HStack(alignment: .firstTextBaseline, spacing: 11) {
                            Text(String(format: "%02d", i + 1)).ui(12, .semibold, Theme.control)
                            Text(steps[i]).ui(13.5, .medium).lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if steps.isEmpty { Text("暂未提供具体步骤").ui(13, .regular, Theme.control) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .controlID(active ? "board-steps" : "")
                if !pin.media.isEmpty {
                    VStack(spacing: 7) {
                        ForEach(pin.media, id: \.path) { file in
                            BoardThumbnail(state: state, file: file, active: active, width: compact ? 116 : 148)
                        }
                    }
                }
            }
        }
        .padding(.top, 3)
    }
}

private struct BoardDecisionBar: View {
    let state: BoardState
    let pin: BoardPin
    let active: Bool

    var body: some View {
        let route = state.pendingDispatches[pin.id]?.target.plan ?? state.route(for: pin)
        let name = state.receiver(route)?.name ?? "接收端"
        if active && state.sending {
            Text("正在等待 \(name) 回执…").ui(13, .medium, Theme.control)
                .frame(maxWidth: .infinity, minHeight: 32).controlID("board-sending")
        } else if let pending = state.pendingDispatches[pin.id] {
            HStack(spacing: 8) {
                Text(pending.queued ? "消息已排队" : "派发待确认").ui(12.5, .medium, Theme.control)
                Spacer(minLength: 0)
                ActionButton("查询回执", kind: .primary, tint: Theme.ink, height: 32, radius: 8) {
                    state.submit(pin)
                }.controlID(active ? "board-check-receipt" : "")
                if !pending.queued {
                    ActionButton("放弃等待", height: 32) { state.abandon(pin) }
                        .help("已发出的消息无法撤回，请先在 \(name) 核对。")
                        .controlID(active ? "board-abandon" : "")
                }
            }
        } else if active, let editor = state.editor {
            let note = editor == .note
            let draft = Binding<String>(
                get: { (note ? state.notes[pin.id] : state.reasons[pin.id]) ?? "" },
                set: { if note { state.notes[pin.id] = $0 } else { state.reasons[pin.id] = $0 } }
            )
            HStack(spacing: 6) {
                WorkbenchTextField(note ? "写下补充意见" : "暂不同意的理由（可选）", text: draft, icon: nil,
                                   height: 32, focusOnAppear: true, submit: { state.submit(pin) },
                                   cancel: { state.editor = nil })
                    .controlID("board-editor")
                ActionButton("取消") { state.editor = nil }.controlID("board-editor-cancel")
                ActionButton(note ? "补充并执行" : "确认不同意", kind: .primary, tint: Theme.ink, height: 32) {
                    state.submit(pin)
                }
                .disabled(note && draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .controlID("board-editor-submit")
            }
            .transition(.identity)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { start; Spacer(minLength: 0); deferActions }
                VStack(alignment: .leading, spacing: 8) { start; deferActions }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var start: some View {
        HStack(spacing: 8) {
            ActionButton("OK，开始干活", kind: .primary, tint: Theme.ink, height: 32, radius: 8) {
                state.submit(pin)
            }.controlID(active ? "board-carousel-start" : "")
            ActionButton("补充一句", kind: .outline, height: 32, radius: 8) { state.editor = .note }
                .controlID(active ? "board-carousel-supplement" : "")
        }
    }

    private var deferActions: some View {
        HStack(spacing: 6) {
            ActionButton("先跳过", height: 32) { state.skip(pin) }
                .controlID(active ? "board-carousel-skip" : "")
            ActionButton("暂不同意", height: 32) { state.editor = .reason }
                .controlID(active ? "board-carousel-decline" : "")
        }
    }
}

struct BoardDeliveryLinks: View {
    let entry: BoardPinEntry
    var interactive = true
    var showStatus = true
    @Environment(Workspace.self) private var workspace

    var body: some View {
        let pin = entry.pin
        BoardWrap(spacing: 8) {
            if showStatus {
                Text(entry.deliveryLabel ?? entry.status.label).ui(12.5, .medium, BoardPalette.sage)
                    .padding(.horizontal, 9).frame(height: 30)
                    .background(BoardPalette.sageWash, in: Capsule())
            }
            if !pin.conversationID.isEmpty, let agent = workspace.board.receiver(pin.route) {
                let source = WorkSource(agent.client, pin.conversationID, title: pin.route.conversationTitle)
                let title = agent.opens(source) ? "打开对话" : "复制会话 ID"
                ActionButton(title, brand: agent.brand, height: 30) {
                    workspace.delivery.open(source)
                }.controlID(interactive ? "board-open-" + pin.id : "")
            }
            if !pin.linkedTaskID.isEmpty {
                ActionButton("交付流水线", icon: "arrow.up.right", kind: .outline, height: 30) {
                    workspace.navigate(.pipeline, id: "work:" + pin.linkedTaskID)
                }.controlID(interactive ? "board-flow-" + pin.id : "")
            }
        }
        .frame(maxWidth: showStatus ? .infinity : nil, alignment: .leading)
    }
}
