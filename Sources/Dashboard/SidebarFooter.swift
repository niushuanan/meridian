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
    @State private var infoOpen = false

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
        Button { infoOpen.toggle() } label: {
            Image(systemName: "info.circle").font(.system(size: 13.5, weight: .regular))
                .foregroundStyle(replayHovered || infoOpen ? Theme.ink : Theme.muted)
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .focusEffectDisabled().controlID("sidebar-tour-replay")
        .accessibilityLabel("指引与关于 Meridian").help("新手指引与关于 Meridian")
        .onHover { replayHovered = $0 }
        .background {
            if infoOpen {
                SelectAnchor(width: 190, close: { infoOpen = false }) {
                    VStack(spacing: 0) {
                        SidebarInfoAction(title: "重播新手指引", icon: "play.circle") {
                            infoOpen = false
                            onReplayTour()
                        }.controlID("sidebar-tour-start")
                        SidebarInfoAction(title: "关于 Meridian", icon: "info.circle", version: "v8.0") {
                            infoOpen = false
                            NSApp.orderFrontStandardAboutPanel(nil)
                        }.controlID("sidebar-about")
                    }.padding(5).frame(width: 190).floatingPanel(radius: 9)
                }
            }
        }
    }
}

private struct SidebarInfoAction: View {
    let title: String
    let icon: String
    var version: String?
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).ui(13, .regular, Theme.control)
                Text(title).ui(12.5)
                Spacer(minLength: 0)
                if let version { Text(version).ui(11.5, .regular, Theme.muted) }
            }
            .padding(.horizontal, 9).frame(height: 31)
            .insetWell(radius: 6, color: hovered ? Theme.pill : .clear)
            .contentShape(Rectangle())
        }
        .onHover { hovered = $0 }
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
