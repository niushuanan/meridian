import SwiftUI
import WorkbenchCore

struct RelayRemoval: View {
    let state: AccountState
    let relay: RelayCard

    private var metaLine: String {
        [relay.host, relay.notes, relay.needsProxy ? "需 cc-switch 路由" : "Responses 直连"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        ConfirmDialog(
            title: "移除中转站「\(relay.name)」？",
            detail: "将从 cc-switch 永久删除此配置，删除后无法恢复，不影响官方账号登录。",
            dialogID: "relay-removal-dialog",
            busy: state.working,
            dismiss: state.dismissPrompt
        ) {
            Text(metaLine).ui(12, .regular, relay.needsProxy ? Theme.waiting : Theme.control)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
        } actions: {
            Spacer()
            ActionButton("取消", kind: .outline, height: 30, radius: 7, action: state.dismissPrompt)
                .controlID("cancel-relay-removal")
            ActionButton("确认移除", kind: .primary, tint: Theme.failed, height: 30, radius: 7) {
                state.confirmRelayRemoval(relay)
            }.controlID("confirm-relay-removal")
        }
    }
}
