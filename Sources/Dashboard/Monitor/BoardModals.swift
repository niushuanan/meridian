import SwiftUI
import Instrument

struct BoardProdConfirmDialog: View {
    let environment: String
    let production: String
    let development: String
    let codeOnly: () -> Void
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        ConfirmDialog(title: "确认执行线上操作？", dialogID: "board-prod-dialog",
                      width: 500, dismiss: cancel) {
            ViewThatFits(in: .vertical) {
                scope.fixedSize(horizontal: false, vertical: true)
                ScrollView { scope }
            }
            .frame(maxHeight: 324).fixedSize(horizontal: false, vertical: true)
            .padding(.top, 15)
        } actions: {
            ActionButton("仅改代码不动线上", height: 30, action: codeOnly)
                .controlID("board-prod-code-only")
            Spacer(minLength: 0)
            ActionButton("取消", kind: .outline, height: 30, action: cancel)
                .keyboardShortcut(.cancelAction).controlID("board-prod-cancel")
            ActionButton("确认并开始干活", kind: .primary, tint: Theme.ink, height: 30, action: confirm)
                .controlID("board-prod-confirm")
        }
    }

    private var scope: some View {
        VStack(alignment: .leading, spacing: 12) {
            boundary("线上操作 · " + environment, production, live: true)
                .controlID("board-prod-boundary")
            boundary("处理方案", development, live: false)
                .controlID("board-prod-development")
        }
    }

    private func boundary(_ title: String, _ text: String, live: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).ui(12, .semibold, live ? Theme.waiting : Theme.ink2)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(live ? BoardPalette.caution.opacity(0.18) : Theme.pill, in: Capsule())
            Text(text).ui(13, .regular, Theme.ink).lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        .padding(13).frame(maxWidth: .infinity, alignment: .leading)
        .insetWell(radius: 10, color: live ? BoardPalette.caution.opacity(0.09) : Theme.inset)
        .hairline(radius: 10)
    }
}
