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
    private var inset: CGFloat { compact ? 20 : 28 }
    private var hasReport: Bool {
        [pin.summary, pin.evidence, pin.origin, pin.modules, pin.dossierPath, pin.rawSample].contains { !$0.isEmpty }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: compact ? 14 : 18) {
                    heading
                    if !pin.metrics.isEmpty { metrics }
                    let intro = pin.evidence.isEmpty ? pin.summary : pin.evidence
                    if !intro.isEmpty {
                        Text(intro).ui(13.5, .regular, Theme.ink2).lineSpacing(4).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true).help(intro).controlID(active ? "board-intro" : "")
                    }
                    if !pin.verificationNote.isEmpty {
                        Text(pin.verificationNote).ui(12, .medium, Theme.waiting).lineLimit(1).help(pin.verificationNote)
                    }
                    if !pin.resolvedSteps.isEmpty || !pin.media.isEmpty { proposal }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 18)
            }
            .scrollBounceBehavior(.basedOnSize).scrollDisabled(!active)
            Hairline()
            if let recovery = entry.recovery {
                recoveryBar(recovery).padding(.top, 14)
            } else if entry.status == .unread {
                BoardDispatchBar(state: state, pin: pin, active: active).padding(.vertical, 8)
                BoardDecisionBar(state: state, pin: pin, active: active)
            } else {
                BoardDeliveryLinks(entry: entry, active: active).padding(.top, 14)
            }
        }
        .padding(.horizontal, inset).padding(.vertical, compact ? 16 : 20)
        .surfaceCard(radius: 16)
        .disabled(!active)
        .controlID(active ? "board-card" : "board-side-" + entry.id)
        .animation(nil, value: active)
    }

    private func recoveryBar(_ item: BoardRecovery) -> some View {
        let id = item.dispatchID
        return VStack(alignment: .leading, spacing: 10) {
            Text(id.isEmpty ? "协作中断，可从原任务继续。" : "协作中断，请先核对 \(item.source.client.name) 是否收到\(item.action)。")
                .ui(13, .medium, Theme.waiting).fixedSize(horizontal: false, vertical: true)
            BoardWrap(spacing: 8) {
                if id.isEmpty {
                    ActionButton("继续协作", kind: .primary, tint: Theme.ink, height: 30) {
                        state.resume(pin)
                    }.controlID(active ? "board-resume" : "")
                } else {
                    ActionButton("查看原对话", height: 30) { state.workspace?.delivery.open(item.source) }
                        .controlID(active ? "board-source" : "")
                    ActionButton("已送达，继续", height: 30) {
                        state.resume(pin, check: .init(id, delivered: true))
                    }.controlID(active ? "board-delivered" : "")
                    ActionButton("未送达，重发", height: 30) {
                        state.resume(pin, check: .init(id, delivered: false))
                    }.controlID(active ? "board-missing" : "")
                }
                ActionButton("交付流水线", height: 30) {
                    state.workspace?.navigate(.pipeline, id: "work:" + pin.linkedTaskID)
                }.controlID(active ? "board-flow-" + pin.id : "")
            }.disabled(state.sending)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(pin.severity.rawValue.uppercased() + " · " + pin.severity.label)
                    .ui(12, .semibold, pin.severity.tone).fixedSize()
                Text(pin.environment).ui(12, .regular, Theme.control).lineLimit(1)
                if pin.seenCount > 1 { Text("复现 \(pin.seenCount) 次").ui(12, .regular, Theme.control) }
                if !pin.prodAction.isEmpty && entry.status == .unread {
                    Text("含线上动作").ui(11.5, .medium, Theme.waiting).fixedSize()
                }
                Spacer(minLength: 0)
                if hasReport {
                    ActionButton("排查详情", height: 24) { state.dossierOpen.toggle() }.controlID(active ? "board-dossier" : "")
                }
            }.frame(height: 24).controlID(active ? "board-card-header" : "")
            Text(pin.title).ui(20, .semibold).lineSpacing(3.5).lineLimit(compact ? 3 : 2)
                .fixedSize(horizontal: false, vertical: true).help(pin.title).controlID(active ? "board-title" : "")
        }
    }

    private var metrics: some View {
        HStack(spacing: 16) {
            ForEach(pin.metrics.prefix(3).indices, id: \.self) { i in
                let metric = pin.metrics[i]
                if i > 0 { Hairline(axis: .vertical) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(metric.value).ui(16, .semibold).monospacedDigit().lineLimit(1)
                    Text(metric.label).ui(11.5, .regular, Theme.control).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(metric.value + " " + metric.label).controlID(active ? "board-metric-" + String(i) : "")
            }
        }
        .frame(height: 40).padding(.vertical, 14).ruled().overlay(alignment: .top) { Hairline() }
        .controlID(active ? "board-metrics" : "")
    }

    private var proposal: some View {
        let steps = pin.resolvedSteps
        let layout = width >= 475 ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                                  : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        return layout {
            if !steps.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    Text("建议改动").ui(13.5, .semibold)
                    ForEach(steps.indices, id: \.self) { i in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(String(i + 1)).ui(12, .medium, Theme.control).monospacedDigit()
                                .frame(width: 18, alignment: .leading)
                            Text(steps[i]).ui(13.5, .regular, Theme.ink2).lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).controlID(active ? "board-steps" : "")
            }
            if !pin.media.isEmpty {
                VStack(spacing: 7) {
                    ForEach(pin.media, id: \.path) { file in
                        BoardThumbnail(state: state, file: file, active: active)
                    }
                }
            }
        }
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
        } else if active && state.editingNote {
            let draft = Binding(get: { state.notes[pin.id] ?? "" }, set: { state.notes[pin.id] = $0 })
            HStack(spacing: 6) {
                WorkbenchTextField("写下补充要求", text: draft, icon: nil,
                                   height: 32, focusOnAppear: true, submit: { state.submit(pin) },
                                   cancel: { state.editingNote = false })
                    .controlID("board-editor")
                ActionButton("取消") { state.editingNote = false }.controlID("board-editor-cancel")
                ActionButton("补充并执行", kind: .primary, tint: Theme.ink, height: 32) {
                    state.submit(pin)
                }
                .disabled(draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
            ActionButton("开始处理", kind: .primary, tint: Theme.ink, height: 32, radius: 8) {
                state.submit(pin)
            }.controlID(active ? "board-carousel-start" : "")
            ActionButton("补充要求", height: 32, radius: 8) { state.editingNote = true }
                .controlID(active ? "board-carousel-supplement" : "")
        }
    }

    private var deferActions: some View {
        HStack(spacing: 6) {
            ActionButton("跳过", height: 32) { state.skip(pin) }
                .controlID(active ? "board-carousel-skip" : "")
            ActionButton("忽略", height: 32) { state.ignore(pin) }
                .controlID(active ? "board-carousel-decline" : "")
        }
    }
}

struct BoardDeliveryLinks: View {
    let entry: BoardPinEntry
    var showStatus = true
    var active = true
    @Environment(Workspace.self) private var workspace

    var body: some View {
        let pin = entry.pin
        BoardWrap(spacing: 8) {
            if showStatus {
                Text(entry.deliveryLabel ?? entry.status.label).ui(12.5, .medium, BoardPalette.sage)
                    .frame(height: 30)
            }
            if entry.recovery != nil {
                ActionButton("查看协作", height: 30) { workspace.board.openPin(entry.id) }
                    .controlID(active ? "board-recovery-" + pin.id : "")
            } else if !pin.conversationID.isEmpty, let agent = workspace.board.receiver(pin.route) {
                let source = WorkSource(agent.client, pin.conversationID, title: pin.route.conversationTitle)
                let title = agent.opens(source) ? "打开对话" : "复制会话 ID"
                ActionButton(title, brand: agent.brand, height: 30) {
                    workspace.delivery.open(source)
                }.controlID(active ? "board-open-" + pin.id : "")
            }
            if !pin.linkedTaskID.isEmpty {
                ActionButton("交付流水线", height: 30) {
                    workspace.navigate(.pipeline, id: "work:" + pin.linkedTaskID)
                }.controlID(active ? "board-flow-" + pin.id : "")
            }
        }
        .frame(maxWidth: showStatus ? .infinity : nil, alignment: .leading)
    }
}
