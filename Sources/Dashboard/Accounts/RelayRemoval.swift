import SwiftUI
import WorkbenchCore

struct RelayRemoval: View {
    let state: AccountState
    let relay: RelayCard

    var body: some View {
        ConfirmDialog(
            title: "移除中转站「\(relay.name)」？",
            detail: "将从 cc-switch 数据库中永久移除此中转配置，删除后无法恢复。官方账号登录与其余配置不受影响。",
            dialogID: "relay-removal-dialog",
            busy: state.working,
            dismiss: state.dismissPrompt
        ) {
            HStack(spacing: 10) {
                RelayIdentity(route: relay)
                Text(relay.needsProxy ? "需 cc-switch 路由" : "Responses 直连")
                    .ui(11.5, .medium, relay.needsProxy ? Theme.waiting : Theme.control).fixedSize()
            }
        } actions: {
            Spacer()
            ActionButton("取消", kind: .outline, height: 32, radius: 8, action: state.dismissPrompt)
                .controlID("cancel-relay-removal")
            ActionButton("确认移除", kind: .primary, tint: Theme.failed, height: 32, radius: 8) {
                state.confirmRelayRemoval(relay)
            }.controlID("confirm-relay-removal")
        }
    }
}
