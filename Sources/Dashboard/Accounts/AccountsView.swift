import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

struct AccountsView: View {
    @Bindable var state: AccountState
    @State private var menuAccount: String?
    @State private var width: CGFloat = 920

    var body: some View {
        let cards = state.cards.filter(\.current) + state.cards.filter { !$0.current }
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: width < 756 ? 6 : 9) {
                    if state.awaitingList {
                        Notice(title: "正在读取账号")
                    } else if cards.isEmpty {
                        Notice(title: state.antigravity == nil ? "尚未添加账号" : "尚未添加 Codex 账号",
                               detail: "通过官方 Codex 登录后，账号将保存在本机。")
                    } else if state.layout == 0 {
                        table(cards)
                    } else {
                        AccountPairs(items: cards, wide: width >= 700, tile: tile)
                    }
                    ActionButton("添加账号", icon: "plus", action: state.add)
                        .padding(.leading, -7)
                        .help("通过官方 codex login 登录并保存至本地 0600 保管库")
                        .disabled(state.signingIn || state.working || state.prompting)
                    if let probe = state.antigravity {
                        AntigravityReadings(probe: probe)
                    }
                    if !state.list.relays.isEmpty || state.list.activeRelayID != nil {
                        RelayAccounts(state: state, width: width)
                    }
                }.frame(maxWidth: Theme.maxPageWidth, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                    .padding(.horizontal, 24).padding(.vertical, width < 756 ? 8 : 12).frame(maxWidth: .infinity)
            }.scrollBounceBehavior(.basedOnSize)
            AccountPolicyBar(state: state, compact: width < 756)
        }
        .overlay(alignment: .bottom) {
            if !state.pending.isEmpty || !state.note.isEmpty || !state.list.issue.isEmpty {
                AccountFloatingBanner(state: state).padding(.bottom, 56)
            }
        }
    }

    private var header: some View {
        PageHeader(page: .accounts) { _ in
            InsetSeg(items: ["列表", "卡片"], selected: $state.layout)
            Spacer(minLength: 0)
            ActionButton(state.refreshing ? "停止刷新" : "刷新额度", icon: "arrow.clockwise", spinning: state.refreshing) {
                if state.refreshing { state.stopRefreshing() } else { state.refresh() }
            }.disabled(state.cards.isEmpty || state.working).help(state.lastUpdate)
            ActionButton("添加账号", icon: "plus", kind: .primary, action: state.add)
                .help("通过官方 codex login 登录并保存至本地 0600 保管库")
                .disabled(state.signingIn || state.working || state.prompting)
        }
    }

    private func table(_ cards: [LoginCard]) -> some View {
        let first = AccountTableLayout.firstDetail(width)
        let second = AccountTableLayout.secondDetail(width)
        let status = AccountTableLayout.status(width)
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("官方账号与订阅").frame(maxWidth: .infinity, alignment: .leading)
                Text("5 小时窗口").frame(width: first, alignment: .leading).controlID("accounts-col-1")
                Text("7 天窗口").frame(width: second, alignment: .leading).controlID("accounts-col-2")
                Text("状态").frame(width: status, alignment: .trailing).controlID("accounts-col-3")
            }.ui(11.5, .medium, Theme.control).padding(.horizontal, 14).frame(height: 32)
                .background(Theme.inset).ruled()
            ForEach(cards) { card in
                HStack(spacing: 0) {
                    identity(card).padding(.trailing, 10)
                    AccountQuota(card: card, now: state.now, firstWidth: first, secondWidth: second)
                    actions(card).frame(width: status, alignment: .trailing)
                }.padding(.vertical, 6).padding(.horizontal, 14).frame(minHeight: width < 756 ? 48 : 50)
                    .background(showing(card) || state.prompt?.id == card.id ? Theme.inset : Theme.canvas)
                    .contentShape(Rectangle()).onHover { hover($0, card) }
                if card.id != cards.last?.id { Hairline() }
            }
        }.surfaceCard()
    }

    private func tile(_ card: LoginCard) -> some View {
        AccountTile(selected: showing(card) || state.prompt?.id == card.id) {
            identity(card)
        } summary: {
            AccountQuota(card: card, now: state.now, flexible: true)
        } footer: {
            HStack {
                if let stamp = card.quota?.updated {
                    Text(Display.date(stamp, "MM/dd HH:mm") + " 更新").ui(11, .regular, Theme.control)
                }
                Spacer(minLength: 0)
                actions(card)
            }
        }.onHover { hover($0, card) }
    }

    private func identity(_ card: LoginCard) -> some View {
        HStack(spacing: 10) {
            BrandSymbol(brand: .codex).frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 4) {
                Text(card.email).ui(13, .medium).textSelection(.enabled)
                let floor = state.settings.floor(for: card.id)
                let parts = [card.plan, state.aliases[card.id] ?? "", card.workspace,
                             floor > 0 ? "下限 \(floor)%" : ""].filter { !$0.isEmpty }
                Text(parts.joined(separator: " · ")).ui(11.5, .regular, Theme.control)
            }.fixedSize(horizontal: false, vertical: true)
            if card.current && !card.saved && state.list.issue.isEmpty {
                Spacer(minLength: 8)
                ActionButton("存入本地保管库", kind: .outline, height: 24, action: state.storeCurrent).disabled(state.working)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func showing(_ card: LoginCard) -> Bool {
        !state.prompting && (state.hovered == card.id || menuAccount == card.id)
    }

    private func hover(_ over: Bool, _ card: LoginCard) {
        if over { state.hovered = card.id }
        else if state.hovered == card.id { state.hovered = nil }
    }

    private func actions(_ card: LoginCard) -> some View {
        let visible = showing(card)
        return HStack(spacing: 4) {
            ActionButton("", icon: "arrow.clockwise", spinning: state.refreshingID == card.id) {
                state.refreshAccount(id: card.id)
            }
                .disabled(state.refreshing || state.working).help("只刷新此账号额度")
                .accessibilityLabel("刷新此账号额度")
                .opacity(visible || state.refreshingID == card.id ? 1 : 0).allowsHitTesting(visible)
            if card.saved { options(card).opacity(visible ? 1 : 0).allowsHitTesting(visible) }
            if card.current {
                Text("当前使用").ui(12, .medium, Theme.done)
            } else if state.pending == card.id {
                ActionButton("取消预约", tint: Theme.waiting, height: 24, action: state.cancel)
            } else {
                ActionButton("切换", kind: .outline, height: 24) { state.choose(card) }
                    .disabled(!state.pending.isEmpty || state.working || state.prompting)
                    .controlID("switch-" + card.id)
            }
        }
    }

    private func options(_ card: LoginCard) -> some View {
        var choices = [SelectOption<String>]()
        if !card.current { choices.append(.init("cli", "打开隔离 CLI")) }
        choices += [.init("alias", "修改本地备注"), .init("save", "备份登录")]
        if !card.current && state.pending != card.id {
            choices.append(.init("remove", "备份后移除", destructive: true))
        }
        return SelectMenu(value: "", options: choices, prompt: "更多账号操作", actions: true,
                          onOpen: { menuAccount = $0 ? card.id : nil }) { action in
            switch action {
            case "cli": state.openCLI(card)
            case "alias": state.choose(card, .rename)
            case "save": state.backup(card)
            case "remove": state.choose(card, .remove)
            default: break
            }
        }.controlID("more-" + card.id).disabled(state.working)
    }
}
