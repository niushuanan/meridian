import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

struct RelayIdentity: View {
    let route: RelayCard
    var active = false

    static func current(_ label: String = "当前中转") -> some View {
        Text(label).ui(10.5, .medium, Theme.done).padding(.horizontal, 6).frame(height: 18)
            .insetWell(radius: 4, color: Theme.done.opacity(0.10)).fixedSize()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if let brand = BrandLogos.resolve(route.name) {
                BrandSymbol(brand: brand).frame(width: 18, height: 18)
            } else {
                Image(systemName: "arrow.left.arrow.right.circle").ui(15, .medium, Theme.control)
                    .frame(width: 18, height: 18)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(route.name).ui(13, .medium)
                    if active { Self.current() }
                }
                Text([route.host, route.notes].filter { !$0.isEmpty }.joined(separator: " · "))
                    .ui(11.5, .regular, Theme.control)
            }.fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct RelayAccounts: View {
    let state: AccountState
    let width: CGFloat
    @State private var hovered: String?
    private var routes: [RelayCard] { state.list.relays }
    private var modelWidth: CGFloat { AccountTableLayout.firstDetail(width) }
    private var usageWidth: CGFloat { AccountTableLayout.secondDetail(width) }
    private var primaryWidth: CGFloat { AccountTableLayout.primaryAction(width) }
    private var actionWidth: CGFloat { AccountTableLayout.status(width) }

    var body: some View {
        HStack(spacing: 8) {
            Text("中转站备用").ui(13, .semibold)
            Text("来自 cc-switch").ui(11.5, .regular, Theme.control)
            Spacer()
            Text("仅作最后兜底 · 保留官方登录").ui(11.5, .regular, Theme.control)
        }.padding(.top, 2)
        if let active = state.list.activeRelayID, !routes.contains(where: { $0.id == active }) {
            HStack {
                Text(state.list.activeRelayHost ?? "中转站").ui(12.5, .medium)
                RelayIdentity.current()
                Spacer()
                restore
            }.padding(12).surfaceCard()
        }
        if !routes.isEmpty {
            if state.layout == 0 { table }
            else { AccountPairs(items: routes, wide: width >= 700, tile: item) }
        }
    }

    private func models(_ route: RelayCard) -> String {
        let first = route.model.isEmpty ? route.models.first ?? "默认模型" : route.model
        return first + (route.models.count > 1 ? " 等 \(route.models.count) 个模型" : "")
    }

    private func usage(_ route: RelayCard) -> some View {
        Text(route.needsProxy ? "需 cc-switch 路由" : "需新开对话重启 Codex 即可")
            .ui(11.5, route.needsProxy ? .medium : .regular, route.needsProxy ? Theme.waiting : Theme.control)
            .lineLimit(1).help(route.needsProxy ? "该渠道未启用 Responses 直连，需通过 cc-switch 代理路由" : "")
    }

    private var restore: some View {
        ActionButton("切回官方", kind: .outline, height: 24, action: state.restoreOfficial)
            .controlID("restore-official").disabled(state.relayBusy)
    }

    private func actions(_ route: RelayCard) -> some View {
        let active = route.id == state.list.activeRelayID
        let blocked = active || state.relayBusy
        return HStack(spacing: 8) {
            Group {
                if active { restore }
                else {
                    ActionButton("切换", kind: .outline, height: 24) { state.chooseRelay(route) }
                        .disabled(route.needsProxy || state.relayBusy).controlID("relay-" + route.id)
                }
            }.frame(width: primaryWidth, alignment: .trailing)
            ActionButton("移除", kind: .remove, tint: !blocked && hovered == route.id ? Theme.failed : nil,
                         height: 24) { state.chooseRelay(route, remove: true) }
                .controlID("remove-relay-" + route.id).disabled(blocked)
                .help(active ? "当前正在使用此中转站，请先切回官方账号后再移除" : "移除中转站")
                .frame(width: 44, alignment: .trailing)
        }
    }

    private func item(_ route: RelayCard) -> some View {
        let active = route.id == state.list.activeRelayID
        let selected = state.relayPrompt?.id == route.id || state.relayRemovePrompt?.id == route.id || hovered == route.id
        return Group {
            if state.layout == 0 { row(route).background(selected ? Theme.inset : Theme.canvas) }
            else { tile(route, selected: selected) }
        }.contentShape(Rectangle()).onHover { hovered = $0 ? route.id : nil }
            .contextMenu {
                Section {
                    Button(active ? "切回官方账号" : "切换至此中转站") {
                        if active { state.restoreOfficial() } else { state.chooseRelay(route) }
                    }.disabled(state.relayBusy || (!active && route.needsProxy))
                }
                if !route.needsProxy {
                    Section {
                        let preferred = state.settings.preferredRelayID == route.id
                        Button(preferred ? "取消首选兜底" : "设为首选兜底") {
                            state.updatePolicy { $0.preferredRelayID = preferred ? "" : route.id }
                        }.disabled(state.working)
                    }
                }
                Section {
                    Button("移除中转站", role: .destructive) { state.chooseRelay(route, remove: true) }
                        .disabled(active || state.relayBusy)
                }
            }
    }

    private func tile(_ route: RelayCard, selected: Bool) -> some View {
        AccountTile(selected: selected) {
            RelayIdentity(route: route, active: route.id == state.list.activeRelayID)
        } summary: {
            VStack(alignment: .leading, spacing: 4) {
                Text(models(route) + (route.needsProxy ? " · 需路由" : " · Responses 直连"))
                    .ui(12, .regular, Theme.ink2)
                usage(route)
            }.fixedSize(horizontal: false, vertical: true)
        } footer: {
            HStack {
                Text(state.fallbackRelay?.id == route.id && state.settings.fallbackToRelay && state.settings.autoSwitchOnLimit
                     ? "官方耗尽时优先兜底" : "来自 cc-switch").ui(11, .regular, Theme.control)
                Spacer(minLength: 0)
                actions(route)
            }
        }
    }

    private func row(_ route: RelayCard) -> some View {
        HStack(spacing: 0) {
            RelayIdentity(route: route, active: route.id == state.list.activeRelayID).padding(.trailing, 10)
            VStack(alignment: .leading, spacing: 4) {
                Text(models(route)).ui(12, .regular, Theme.ink2)
                Text(route.needsProxy ? "暂不支持直连" : "Responses 直连").ui(11.5, .regular, Theme.control)
            }.padding(.trailing, 12).frame(width: modelWidth, alignment: .leading)
            usage(route).padding(.trailing, 12).frame(width: usageWidth, alignment: .leading)
            actions(route)
        }.padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 48)
    }

    private var table: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("中转渠道与接口").frame(maxWidth: .infinity, alignment: .leading)
                Text("模型与协议").frame(width: modelWidth, alignment: .leading).controlID("relay-col-1")
                Text("使用说明").frame(width: usageWidth, alignment: .leading).controlID("relay-col-2")
                Text("状态").frame(width: actionWidth, alignment: .trailing).controlID("relay-col-3")
            }.ui(11.5, .medium, Theme.control).padding(.horizontal, 14).frame(height: 32)
                .background(Theme.inset).ruled()
            ForEach(routes) { route in
                item(route)
                if route.id != routes.last?.id { Hairline() }
            }
        }.surfaceCard()
    }
}
