import SwiftUI
import MenuPanel
import WorkbenchCore

// Shared list columns align the official and relay tables on the Accounts page.
enum AccountTableLayout {
    static func firstDetail(_ width: CGFloat) -> CGFloat { width >= 800 ? 204 : 156 }
    static func secondDetail(_ width: CGFloat) -> CGFloat { width >= 800 ? 184 : 156 }
    static func primaryAction(_ width: CGFloat) -> CGFloat { width >= 800 ? 80 : 72 }
    static func status(_ width: CGFloat) -> CGFloat { primaryAction(width) + 8 + 44 }
}

// One row negotiates a common height. An empty last slot keeps the same column width.
struct AccountPairs<Item: Identifiable, Tile: View>: View where Item.ID == String {
    let items: [Item]
    let wide: Bool
    @ViewBuilder var tile: (Item) -> Tile

    var body: some View {
        let starts = Array(stride(from: 0, to: items.count, by: wide ? 2 : 1))
        VStack(spacing: 9) {
            ForEach(starts, id: \.self) { i in
                HStack(alignment: .top, spacing: 12) {
                    tile(items[i]).frame(minWidth: 0, maxWidth: .infinity)
                    if wide {
                        if i + 1 < items.count {
                            tile(items[i + 1]).frame(minWidth: 0, maxWidth: .infinity)
                        } else { Color.clear.frame(maxWidth: .infinity) }
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct AccountTile<Identity: View, Summary: View, Footer: View>: View {
    var selected: Bool
    @ViewBuilder var identity: () -> Identity
    @ViewBuilder var summary: () -> Summary
    @ViewBuilder var footer: () -> Footer
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            identity().padding(.bottom, 7)
            summary().frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
            Spacer(minLength: 0)
            Hairline().padding(.top, 10)
            footer().frame(height: 26).padding(.top, 8)
        }.padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 150, maxHeight: .infinity, alignment: .topLeading)
            .background(selected ? Theme.inset : Theme.canvas).surfaceCard()
            .contentShape(Rectangle())
    }
}

extension SwitchPolicy {
    var title: String {
        switch self {
        case .confirm: "安全确认后重启 Codex"
        case .restart: "切换后重启 Codex"
        case .later: "退出后自动切换"
        }
    }
}

struct AccountPolicyBar: View {
    let state: AccountState
    let compact: Bool
    @State private var open = false
    @State private var hover = false

    private var stamp: some View {
        Text(state.list.lastBackup.map { "上次备份 " + Display.date($0, "MM/dd HH:mm") } ?? "暂无备份")
            .ui(11.5, .regular, Theme.control)
            .help(state.usageNotice + "。切换前会备份登录或配置，文件仅当前用户可读写。")
    }

    private var summary: String {
        let policy = state.settings
        guard policy.autoSwitchOnLimit else { return "已关闭" }
        let threshold = policy.switchThresholdPercent, count = policy.accountQuotaFloors.count
        var text = threshold == 0 ? "耗尽时切" : compact ? "<\(threshold)%" : "低于 \(threshold)%"
        if count > 0 {
            if !compact { text += " · \(count) 项下限" }
            else if threshold == 0 { text = "\(count) 项下限" }
        }
        if policy.fallbackToRelay && state.fallbackRelay != nil {
            text += compact || count > 0 ? " · 兜底" : " · 中转兜底"
        }
        return text
    }

    private var detail: String {
        let policy = state.settings, threshold = policy.switchThresholdPercent
        var lines = [policy.autoSwitchOnLimit ? "自动切号已开启" : "自动切号已关闭，设置已保留"]
        lines.append(threshold == 0 ? "全局仅在额度耗尽时切号" : "5h 或 7d 剩余额度 ≤ \(threshold)% 时切号")
        for card in state.list.saved {
            let floor = policy.floor(for: card.id)
            if floor > 0 { lines.append("\(card.email) · 下限 \(floor)% · 生效 \(policy.effectiveThreshold(for: card.id))%") }
        }
        if policy.fallbackToRelay {
            lines.append(state.fallbackRelay.map { "中转兜底 · " + $0.name } ?? "暂无可用的直连中转站")
        }
        lines.append("由 Antigravity 读取本页策略并按 Skill 自主判断切号。")
        return lines.joined(separator: "\n")
    }

    private var automatic: some View {
        let enabled = state.settings.autoSwitchOnLimit
        return Button { open.toggle() } label: {
            HStack(spacing: 6) {
                Text("自动切号").ui(12.5, .medium, Theme.control)
                ViewThatFits(in: .horizontal) {
                    Text(summary).fixedSize()
                    Text(enabled ? "已开" : "已关闭").fixedSize()
                }.ui(12.5, .medium, enabled ? Theme.ink : Theme.control)
                Image(systemName: "chevron.up").ui(9, .medium, Theme.control)
            }.lineLimit(1).padding(.horizontal, 8).frame(height: SelectMetrics.height)
                .insetWell(radius: Theme.rowRadius, color: open ? Theme.selection : hover ? Theme.pill : .clear)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).focusEffectDisabled().onHover { hover = $0 }
            .help(detail).controlID("auto-switch")
            .background {
                if open {
                    SelectAnchor(width: AutoSwitchPanel.width, aboveTrailing: true, close: { open = false }) {
                        AutoSwitchPanel(state: state)
                    }
                }
            }
    }

    var body: some View {
        HStack(spacing: 12) {
            stamp.fixedSize()
            Spacer(minLength: 0)
            automatic
            SelectMenu(value: state.policy, options: SwitchPolicy.allCases.map { SelectOption($0, $0.title) },
                       maxWidth: 254, triggerTitle: compact ? nil : "切号策略  " + state.policy.title) { state.policy = $0 }
                .controlID("switch-policy")
        }.frame(maxWidth: Theme.maxPageWidth).padding(.horizontal, 24)
            .frame(maxWidth: .infinity).frame(height: 44).overlay(alignment: .top) { Hairline() }
    }
}
