import SwiftUI
import Instrument
import WorkbenchCore

struct BoardPinSheet: View {
    let state: BoardState
    let entry: BoardPinEntry
    let viewport: CGSize
    let origin: CGPoint
    let width: CGFloat
    let maxHeight: CGFloat
    private enum Decision { case note, decline }
    @Environment(Workspace.self) private var workspace
    @State private var decision: Decision?
    @State private var draft = ""
    @State private var logs = false
    @State private var moved: CGSize = .zero
    @State private var dragStart: CGSize?

    private var pin: BoardPin { entry.pin }
    private var height: CGFloat { min(maxHeight, pin.media.isEmpty ? 346 : 450) }

    private var position: CGPoint {
        let x = min(viewport.width - width - 10, max(10, origin.x + moved.width))
        let y = min(viewport.height - height - 69, max(12, origin.y + moved.height))
        return CGPoint(x: x, y: y)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Text(pin.title).ui(16, .semibold).lineSpacing(2)
                    .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                    .contentShape(Rectangle()).gesture(moveTitle)
                    .controlID("board-sheet-title-" + entry.id)
                ActionButton("", icon: "xmark") { state.close(entry.id) }
                    .controlLabel("关闭详情").controlID("board-close-" + entry.id)
            }
            .padding(.horizontal, 17).padding(.top, 14).padding(.bottom, 10)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        BoardLabels(entry: entry, limit: 4)
                        let fact = pin.media.isEmpty && pin.summary.isEmpty ? "" : pin.evidence
                        let facts = [fact, pin.origin].filter { !$0.isEmpty }.joined(separator: "\n")
                        if !facts.isEmpty {
                            Text(facts).ui(13, .regular, Theme.ink2).lineSpacing(5)
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                        if pin.media.isEmpty { comparison }
                        else { BoardProposal(pin: pin) { comparison } }
                        if logs {
                            Text(pin.rawSample).font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(Theme.control).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .controlID("board-log-" + entry.id).id("log")
                        }
                    }
                    .padding(.horizontal, 17).padding(.bottom, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: logs) { _, show in if show { reader.scrollTo("log", anchor: .top) } }
            }
            Hairline()
            footer
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .boardSurface(pin.kind, spread: 182)
        .controlID("board-sheet-" + entry.id)
        .simultaneousGesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { _ in state.focus(entry.id) })
        .offset(x: position.x, y: position.y)
    }

    private var moveTitle: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                if dragStart == nil {
                    dragStart = CGSize(width: position.x - origin.x, height: position.y - origin.y)
                }
                if let dragStart {
                    moved = CGSize(width: dragStart.width + value.translation.width,
                                   height: dragStart.height + value.translation.height)
                }
            }
            .onEnded { _ in dragStart = nil }
    }

    @ViewBuilder private var comparison: some View {
        let current = pin.summary.isEmpty ? pin.evidence : pin.summary
        if !current.isEmpty || !pin.proposal.isEmpty {
            VStack(alignment: .leading, spacing: 11) {
                if !current.isEmpty { row("现状", current, proposed: false) }
                if !pin.proposal.isEmpty { row("拟改", pin.proposal, proposed: true) }
            }
            .padding(13).frame(maxWidth: .infinity, alignment: .leading)
            .insetWell(radius: 9, color: BoardPalette.canvas)
        }
    }

    private func row(_ label: String, _ text: String, proposed: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label).ui(11, .semibold, proposed ? BoardPalette.sage : Theme.failed)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(proposed ? BoardPalette.sageWash : Theme.failed.opacity(0.09), in: Capsule())
                .fixedSize()
            Text(text).ui(12.5, .regular, Theme.ink).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                if let label = entry.deliveryLabel {
                    ActionButton(label, icon: "arrow.up.right", kind: .outline, tint: BoardPalette.sage) {
                        workspace.navigate(.pipeline, id: "work:" + pin.linkedTaskID)
                    }.controlID("board-delivery-" + pin.id)
                } else if entry.status == .unread {
                    ActionButton("OK，直接执行", kind: decision == nil ? .primary : .outline, tint: Theme.ink) {
                        state.execute(pin)
                    }.controlID("board-execute-" + pin.id)
                    ActionButton("补充意见", kind: .outline) { toggle(.note) }
                        .controlID("board-note-" + pin.id)
                    ActionButton("暂不同意", kind: .outline) { toggle(.decline) }
                        .controlID("board-decline-" + pin.id)
                } else {
                    Text(entry.status.label).ui(12.5, .medium, Theme.control)
                }
                Spacer(minLength: 0)
                if !pin.rawSample.isEmpty {
                    ActionButton(logs ? "收起日志" : "日志") { logs.toggle() }
                        .controlID("board-logs-" + pin.id)
                }
            }
            // Keep the draft with its sheet, but only mount the front sheet's field editor.
            if let decision, state.reviews.last?.id == pin.id {
                let note = decision == .note
                HStack(spacing: 8) {
                    WorkbenchTextField(note ? "写下补充意见" : "写下原因，方便下次巡检避开（可选）",
                                       text: $draft, icon: nil, focusOnAppear: true,
                                       submit: submit, cancel: { self.decision = nil })
                    ActionButton(note ? "补充并执行" : "确认不同意", kind: note ? .primary : .remove,
                                 action: submit).controlID("board-confirm-" + pin.id)
                }
                .transition(.identity) // A fading field can retain AppKit focus when its sheet moves behind another.
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 13)
    }

    private func toggle(_ next: Decision) {
        draft = ""
        decision = next == decision ? nil : next
    }

    private func submit() {
        if decision == .note { state.execute(pin, note: draft) }
        else if decision == .decline { state.decline(pin, reason: draft) }
    }
}

private struct BoardProposal<Fallback: View>: View {
    let pin: BoardPin
    @ViewBuilder let fallback: () -> Fallback
    @Environment(Workspace.self) private var workspace
    @State private var player = MediaPlayer()
    @State private var index = 0

    var body: some View {
        let file = pin.media[min(index, pin.media.count - 1)]
        let visible = workspace.page == .board && workspace.delivery.windowVisible
        VStack(alignment: .leading, spacing: 10) {
            if pin.media.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    InsetSeg(items: pin.media.map(\.caption), selected: $index, compact: true)
                }
            }
            if let image = player.image {
                Image(decorative: image, scale: 2).resizable().interpolation(.high).scaledToFit()
                    .frame(maxWidth: .infinity).controlID("board-image-" + pin.id)
            } else if player.failed {
                fallback()
                Text("方案图暂时无法打开").ui(12, .regular, Theme.control)
            }
        }
        .onChange(of: visible ? file.path : nil, initial: true) { _, path in
            if path != nil { player.load(file, pixels: 1080, animate: false, autoplay: false) }
            else { player.clear() }
        }
        .onDisappear { player.clear() }
    }
}
