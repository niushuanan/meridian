import SwiftUI
import WorkbenchCore

struct AccountActions: View {
    @Bindable var state: AccountState

    var body: some View {
        if let relay = state.relayPrompt {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("切换至备用中转站 · \(relay.name)（\(relay.host)）").ui(13, .semibold)
                    Text("官方旧对话无法续聊，切换后需新开对话。官方登录和 config.toml 的其余配置会原样保留。")
                        .ui(12, .regular, Theme.ink2)
                    if state.store != nil, CodexClient.desktop != nil {
                        Text(state.policy == .later ? "将在 Codex 退出后切换。" : "确认后会重启 Codex，请先保存进度。")
                            .ui(11.5, .medium, Theme.graphite)
                    }
                }.fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                ActionButton("取消", action: state.dismissPrompt)
                ActionButton("确认切换", kind: .primary) { state.confirmRelay(relay) }
            }.padding(.horizontal, 24).padding(.vertical, 12).background(Theme.inset).ruled()
                .disabled(state.working)
        } else if let card = state.prompt {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(card.email + " · " + card.workspace).ui(13, .semibold)
                    Spacer()
                    Button("取消") { state.prompt = nil }.ui(12.5, .medium, Theme.ink2).focusEffectDisabled()
                }
                switch state.intent {
                case .rename:
                    HStack {
                        WorkbenchTextField("本地备注，留空可清除", text: $state.draft, icon: nil, focusOnAppear: true,
                                           submit: { state.saveAlias(card) }, cancel: { state.prompt = nil })
                        ActionButton("保存备注", kind: .primary) { state.saveAlias(card) }
                    }
                case .remove:
                    HStack {
                        Text("只移除保管库中的登录，保留 0600 备份和独立 CLI 的其他文件。").ui(12, .regular, Theme.ink2)
                        Spacer()
                        ActionButton("备份后移除", tint: Theme.failed) { state.backup(card, remove: true) }
                    }
                case .change: choice(card)
                }
            }
            .padding(.horizontal, 22).padding(.vertical, 15).ruled()
            .disabled(state.working)
        }
        if !state.pending.isEmpty {
            let target = state.cards.first { $0.id == state.pending }?.email
                ?? state.list.relays.first { $0.id == state.pending }?.name ?? "目标账号"
            HStack {
                Text("已预约切换至 \(target)，等待 ChatGPT 和 Codex 进程退出。").ui(12, .regular, Theme.ink2)
                Spacer()
                Button("取消预约") { state.cancel() }.focusEffectDisabled().ui(12, .medium)
            }.padding(.horizontal, 22).frame(minHeight: 38).ruled()
        }
        if !state.note.isEmpty || !state.list.issue.isEmpty {
            HStack(spacing: 12) {
                Text(state.note.isEmpty ? state.list.issue : state.note).ui(12, .regular, Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if state.signingIn { Button("取消登录") { state.cancelLogin() }.focusEffectDisabled() }
                else if !state.note.isEmpty {
                    Button { state.note = "" } label: { Image(systemName: "xmark").ui(11) }.focusEffectDisabled()
                }
            }.padding(.horizontal, 22).padding(.vertical, 10).ruled()
        }
    }

    @ViewBuilder private func choice(_ card: LoginCard) -> some View {
        let running = state.store != nil && CodexClient.desktop != nil
        let activeCount = running ? ThreadResumer.detectActive(codexHome: state.store!.codexHome, since: CodexClient.desktopLaunchDate).count : 0
        let message = running ?
            (activeCount > 0 ? "当前有 " + String(activeCount) + " 条运行中对话，" : "重启会中断桌面任务，") +
            "重启后会自动发送继续指令衔接。Meridian 只请求正常退出，所有 Codex 进程退出后才备份并更换默认登录。" :
            "切换前会备份当前登录。若还有 Codex 进程，会等它们退出后再切换。"
        Text(message).ui(12, .regular, Theme.ink2).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        HStack {
            Spacer()
            if running || state.policy == .later {
                ActionButton("预约退出后切换", kind: state.policy == .later ? .primary : .outline) {
                    state.confirm(card, policy: .later)
                }.disabled(!state.list.issue.isEmpty)
            }
            ActionButton(running ? "退出并切换，重启 ChatGPT" : "确认切换", kind: state.policy == .later ? .outline : .primary) {
                state.confirm(card, policy: .confirm, restart: running)
            }.disabled(!state.list.issue.isEmpty)
        }
    }
}
