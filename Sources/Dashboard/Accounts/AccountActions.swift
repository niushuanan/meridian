import SwiftUI
import MenuPanel
import WorkbenchCore

struct AccountPromptDialog: View {
    @Bindable var state: AccountState
    let card: LoginCard

    private var running: Bool { state.store != nil && CodexClient.desktop != nil }

    private var activeCount: Int {
        guard running, let store = state.store else { return 0 }
        return ThreadResumer.detectActive(codexHome: store.codexHome, since: CodexClient.desktopLaunchDate).count
    }

    private var quotaSummary: String {
        card.readings(at: state.now).map { $0.label + " " + Display.percent($0.remaining) }.joined(separator: " · ")
    }

    private var subtitle: String {
        [card.plan, state.aliases[card.id] ?? "", card.workspace].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var switchDetail: String {
        if running {
            return activeCount > 0
                ? "当前有 \(activeCount) 条运行中对话，重启 Codex 后将自动衔接。切换前会自动备份当前登录。"
                : "切换会正常退出并重启 Codex，切换前会自动备份当前登录。"
        }
        if state.policy == .later {
            return "切换前会自动备份当前登录。若还有 Codex 进程，会在退出后自动切换。"
        }
        return "切换前会自动备份当前登录，确认后立即生效。"
    }

    var body: some View {
        switch state.intent {
        case .change:
            ConfirmDialog(
                title: "切换 Codex 账号？",
                detail: switchDetail,
                dialogID: "account-switch-dialog",
                busy: state.working,
                dismiss: state.dismissPrompt
            ) {
                accountSummary
            } actions: {
                switchActions
            }
        case .rename:
            ConfirmDialog(
                title: "修改本地备注",
                dialogID: "account-rename-dialog",
                busy: state.working,
                dismiss: state.dismissPrompt
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    accountSummary
                    WorkbenchTextField("本地备注，留空可清除", text: $state.draft, icon: nil, height: 30, focusOnAppear: true,
                                       submit: { state.saveAlias(card) }, cancel: state.dismissPrompt)
                }
            } actions: {
                Spacer()
                ActionButton("取消", kind: .outline, height: 32, radius: 8, action: state.dismissPrompt)
                    .controlID("cancel-account-prompt")
                ActionButton("保存备注", kind: .primary, tint: Theme.ink, height: 32, radius: 8) {
                    state.saveAlias(card)
                }.controlID("confirm-account-rename")
            }
        case .remove:
            ConfirmDialog(
                title: "备份后移除该账号？",
                detail: "只移除保管库中的登录，保留 0600 备份和独立 CLI 的其他文件。",
                dialogID: "account-remove-dialog",
                busy: state.working,
                dismiss: state.dismissPrompt
            ) {
                accountSummary
            } actions: {
                Spacer()
                ActionButton("取消", kind: .outline, height: 32, radius: 8, action: state.dismissPrompt)
                    .controlID("cancel-account-prompt")
                ActionButton("备份后移除", kind: .primary, tint: Theme.failed, height: 32, radius: 8) {
                    state.backup(card, remove: true)
                }.controlID("confirm-account-remove")
            }
        }
    }

    private var accountSummary: some View {
        HStack(spacing: 10) {
            BrandSymbol(brand: .codex).frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(card.email).ui(13, .semibold, Theme.ink).lineLimit(1)
                if !subtitle.isEmpty || !quotaSummary.isEmpty {
                    HStack(spacing: 8) {
                        if !subtitle.isEmpty { Text(subtitle).ui(11.5, .regular, Theme.control).lineLimit(1) }
                        Spacer(minLength: 0)
                        if !quotaSummary.isEmpty { Text(quotaSummary).ui(11.5, .medium, Theme.control).fixedSize() }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var switchActions: some View {
        let blocked = !state.list.issue.isEmpty
        if running || state.policy == .later {
            if state.policy == .later {
                ActionButton(running ? "重启并切换" : "立即切换", height: 32, radius: 8) {
                    state.confirm(card, policy: .confirm, restart: running)
                }.disabled(blocked).padding(.leading, -7).controlID("confirm-account-switch-now")
                Spacer(minLength: 0)
                ActionButton("取消", kind: .outline, height: 32, radius: 8, action: state.dismissPrompt)
                    .controlID("cancel-account-prompt")
                ActionButton("退出后再切", kind: .primary, tint: Theme.ink, height: 32, radius: 8) {
                    state.confirm(card, policy: .later)
                }.disabled(blocked).controlID("confirm-account-switch")
            } else {
                ActionButton("退出后再切", height: 32, radius: 8) {
                    state.confirm(card, policy: .later)
                }.disabled(blocked).padding(.leading, -7).controlID("schedule-account-switch")
                Spacer(minLength: 0)
                ActionButton("取消", kind: .outline, height: 32, radius: 8, action: state.dismissPrompt)
                    .controlID("cancel-account-prompt")
                ActionButton("重启并切换", kind: .primary, tint: Theme.ink, height: 32, radius: 8) {
                    state.confirm(card, policy: .confirm, restart: true)
                }.disabled(blocked).controlID("confirm-account-switch")
            }
        } else {
            Spacer(minLength: 0)
            ActionButton("取消", kind: .outline, height: 32, radius: 8, action: state.dismissPrompt)
                .controlID("cancel-account-prompt")
            ActionButton("确认切换", kind: .primary, tint: Theme.ink, height: 32, radius: 8) {
                state.confirm(card, policy: .confirm, restart: false)
            }.disabled(blocked).controlID("confirm-account-switch")
        }
    }
}

struct RelaySwitchDialog: View {
    let state: AccountState
    let relay: RelayCard

    private var detail: String {
        var text = "官方旧对话无法续聊，切换后需新开对话。官方登录和其余配置会原样保留。"
        if state.store != nil, CodexClient.desktop != nil {
            text += state.policy == .later ? "将在 Codex 退出后切换。" : "确认后会重启 Codex。"
        }
        return text
    }

    var body: some View {
        ConfirmDialog(
            title: "切换至备用中转站？",
            detail: detail,
            dialogID: "relay-switch-dialog",
            busy: state.working,
            dismiss: state.dismissPrompt
        ) {
            HStack(spacing: 10) {
                RelayIdentity(route: relay)
                Text("Responses 直连").ui(11.5, .medium, Theme.control).fixedSize()
            }
        } actions: {
            Spacer()
            ActionButton("取消", kind: .outline, height: 32, radius: 8, action: state.dismissPrompt)
                .controlID("cancel-relay-switch")
            ActionButton("确认切换", kind: .primary, tint: Theme.ink, height: 32, radius: 8) {
                state.confirmRelay(relay)
            }.controlID("confirm-relay-switch")
        }
    }
}

struct AccountFloatingBanner: View {
    let state: AccountState

    var body: some View {
        VStack(spacing: 8) {
            if !state.pending.isEmpty {
                let target = state.cards.first { $0.id == state.pending }?.email
                    ?? state.list.relays.first { $0.id == state.pending }?.name ?? "目标账号"
                FloatingToast(text: "已预约切换至 \(target)，等待 Codex 进程退出。") {
                    ActionButton("取消预约", kind: .outline, height: 24, action: state.cancel)
                }
            }
            if !state.note.isEmpty || !state.list.issue.isEmpty {
                let message = state.note.isEmpty ? state.list.issue : state.note
                FloatingToast(text: message,
                              tone: state.note.isEmpty ? Theme.waiting : Theme.ink2,
                              dismiss: !state.signingIn && !state.note.isEmpty ? { state.note = "" } : nil) {
                    if state.signingIn {
                        ActionButton("取消登录", kind: .outline, height: 24, action: state.cancelLogin)
                    }
                }
            }
        }
        .padding(.horizontal, 24)
    }
}
