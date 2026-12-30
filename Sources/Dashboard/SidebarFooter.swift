import SwiftUI
import Instrument
import MenuPanel

struct SidebarFooter: View {
    let model: Workspace
    let isSettingsSelected: Bool
    let onOpenSettings: () -> Void
    let onReplayTour: () -> Void
    @State private var settingsHovered = false
    @State private var replayHovered = false

    var body: some View {
        let accounts = model.accounts
        VStack(spacing: 0) {
            if model.visiblePrimaryPages.contains(.accounts), !accounts.list.cards.isEmpty || accounts.list.activeRelayID != nil {
                SidebarAccount(model: model)
            }
            Hairline(color: Theme.line).padding(.horizontal, 10)
            HStack(spacing: 6) {
                settings
                replay
            }
            .tourAnchor(.toolbar, active: model.tourActive)
            .scrollTargetFrame("sidebar-tools")
            .padding(.horizontal, 10).padding(.vertical, 8)
        }
    }

    private var settings: some View {
        Button(action: onOpenSettings) {
            HStack(spacing: 9) {
                Image(systemName: "gearshape").font(.system(size: 14)).frame(width: 16)
                    .accessibilityHidden(true)
                Text("系统设置")
            }
            .ui(13, isSettingsSelected ? .medium : .regular, isSettingsSelected ? Theme.ink : Theme.ink2)
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, alignment: .leading).frame(height: Theme.rowHeight)
            .insetWell(radius: Theme.rowRadius,
                       color: isSettingsSelected ? Theme.canvas : settingsHovered ? Theme.pillHover : .clear)
            .drawingGroup()
            .contentShape(Rectangle())
        }
        .focusEffectDisabled().controlID("sidebar-settings")
        .accessibilityAddTraits(isSettingsSelected ? [.isSelected] : [])
        .onHover { settingsHovered = $0 }
    }

    private var replay: some View {
        Button(action: onReplayTour) {
            Text("i").font(.system(size: 16, weight: .medium, design: .monospaced))
                .foregroundStyle(replayHovered ? Theme.ink : Theme.control)
                .frame(width: 28, height: 28)
                .insetWell(radius: Theme.rowRadius, color: replayHovered ? Theme.pillHover : .clear)
                .contentShape(Rectangle())
        }
        .focusEffectDisabled().controlID("sidebar-tour-replay")
        .accessibilityLabel("重播新手指引").help("重播新手指引")
        .onHover { replayHovered = $0 }
    }
}

private struct SidebarAccount: View {
    let model: Workspace

    var body: some View {
        Button { model.navigate(.accounts) } label: {
            let accounts = model.accounts.list
            HStack(spacing: 7) {
                if let active = accounts.activeRelayID {
                    let route = accounts.relays.first { $0.id == active }
                    let name = route?.name ?? accounts.activeRelayHost ?? "中转站"
                    Image(systemName: "arrow.left.arrow.right.circle").ui(14, .medium, Theme.control)
                    ViewThatFits(in: .horizontal) {
                        Text(name).fixedSize()
                        Text("中转站")
                    }.help(name)
                    Spacer(minLength: 0)
                    Text("当前中转").foregroundStyle(Theme.done).fixedSize().controlID("sidebar-relay-current")
                } else {
                    BrandSymbol(brand: .codex).frame(width: 15, height: 15)
                    if let card = accounts.current {
                        let name = model.accounts.aliases[card.id] ?? card.name
                        let label = name + " · " + card.plan
                        ViewThatFits(in: .horizontal) {
                            Text(label).fixedSize()
                            Text(name).fixedSize()
                            Text(card.summary.title + " · " + card.plan).fixedSize()
                            Text("官方账号")
                        }.help(label)
                    } else { Text(accounts.legacyLogin ? "API 密钥登录" : "Codex 未登录") }
                    Spacer(minLength: 0)
                    if let quota = accounts.current?.readings(at: model.accounts.now).first {
                        Text(quota.label + " " + Display.percent(quota.remaining))
                            .foregroundStyle(Color(nsColor: Daylight.quota(quota.remaining))).fixedSize()
                    }
                }
            }.ui(12, .medium).padding(.horizontal, 18).frame(height: 44).contentShape(Rectangle())
        }.focusEffectDisabled().controlID("sidebar-account")
    }
}
