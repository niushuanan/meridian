import SwiftUI
import WorkbenchCore

struct RelayRemoval: View {
    let state: AccountState
    let relay: RelayCard

    var body: some View {
        ZStack {
            Theme.ink.opacity(0.12).contentShape(Rectangle())
                .onTapGesture { if !state.working { state.dismissPrompt() } }
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: "trash").ui(13, .medium, Theme.failed)
                            .frame(width: 28, height: 28).insetWell(radius: 8, color: Theme.failed.opacity(0.10))
                        Text("移除中转站「\(relay.name)」？").ui(14, .semibold)
                    }
                    HStack(spacing: 10) {
                        RelayIdentity(route: relay)
                        Text(relay.needsProxy ? "需 cc-switch 路由" : "Responses 直连")
                            .ui(11.5, .medium, relay.needsProxy ? Theme.waiting : Theme.control).fixedSize()
                    }.padding(.horizontal, 12).padding(.vertical, 10)
                        .insetWell(radius: 8).hairline(radius: 8, color: Theme.lineSoft)
                    Text("将从 cc-switch 数据库中永久移除此中转配置，删除后无法恢复。官方账号登录与其余配置不受影响。")
                        .ui(12.5, .regular, Theme.ink2).tracking(-0.35).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }.padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 18)
                Hairline(color: Theme.lineSoft)
                HStack(spacing: 8) {
                    Spacer()
                    ActionButton("取消", kind: .outline, height: 28, action: state.dismissPrompt)
                        .controlID("cancel-relay-removal")
                    ActionButton("确认移除", kind: .primary, tint: Theme.failed, height: 28) {
                        state.confirmRelayRemoval(relay)
                    }.controlID("confirm-relay-removal")
                }.padding(.horizontal, 18).padding(.vertical, 12).background(Theme.inset)
                    .disabled(state.working)
            }.frame(width: 396).floatingPanel(radius: 14, opacity: 1)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .controlID("relay-removal-dialog")
        }
    }
}
