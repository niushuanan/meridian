import SwiftUI
import Instrument

extension BoardState {
    struct Ignored {
        let id: String
        let title: String
        var reason: String?
    }

    func undoIgnore() {
        guard let ignored else { return }
        do {
            try changeIgnored(ignored.id) {
                $0.status = .unread
                $0.declinedReason = ""
            }
            undoTimer?.cancel()
            self.ignored = nil
            if layout == .carousel, mode == .review { openPin(ignored.id, fromGrid: fromGrid) }
        } catch { flash(error.localizedDescription, isError: true) }
    }

    func saveReason() {
        guard let ignored, let draft = ignored.reason else { return }
        let reason = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reason.isEmpty else { return }
        do {
            try changeIgnored(ignored.id) { $0.declinedReason = reason }
            finishIgnore()
            flash("已记录忽略原因")
        } catch { flash(error.localizedDescription, isError: true) }
    }

    private func changeIgnored(_ id: String, edit: (inout BoardPin) -> Void) throws {
        try changePin(id) { pin in
            guard pin.status == .declined else { throw Problem("这条发现的状态已更新，请重新查看。") }
            edit(&pin)
        }
    }
}

struct BoardUndoNotice: View {
    @Bindable var state: BoardState
    let ignored: BoardState.Ignored

    var body: some View {
        HStack(spacing: 8) {
            if ignored.reason != nil {
                let text = Binding(get: { state.ignored?.reason ?? "" }, set: { state.ignored?.reason = $0 })
                WorkbenchTextField("为什么忽略这项发现？", text: text, icon: nil, height: 30,
                                   focusOnAppear: true, submit: state.saveReason,
                                   cancel: { state.offerUndo() })
                    .frame(width: 310).controlID("board-ignore-reason")
                ActionButton("取消") { state.offerUndo() }
                ActionButton("保存", kind: .primary, action: state.saveReason)
                    .disabled(text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .controlID("board-ignore-save")
            } else {
                Text("已忽略「\(ignored.title)」").ui(12.5, .medium).lineLimit(1)
                ActionButton("撤销", tint: Theme.ink, action: state.undoIgnore).controlID("board-ignore-undo")
                Hairline(axis: .vertical).frame(height: 12)
                ActionButton("补充原因") { state.ignored?.reason = "" }.controlID("board-ignore-edit")
            }
        }
        .frame(maxWidth: 560).padding(.horizontal, 16).padding(.vertical, 7)
        .background(Theme.canvas)
        .overlay(alignment: .top) { Hairline() }
        .controlID("board-ignore-notice")
    }
}
