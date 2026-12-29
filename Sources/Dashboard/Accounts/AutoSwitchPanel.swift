import SwiftUI
import MenuPanel
import WorkbenchCore

struct AutoSwitchPanel: View {
    static let width: CGFloat = 364
    private static let presets = [0, 5, 10, 20, 30]
    let state: AccountState

    private var threshold: Binding<Int> {
        Binding(get: { state.settings.switchThresholdPercent },
                set: { value in state.updatePolicy { $0.switchThresholdPercent = value } })
    }

    var body: some View {
        let enabled = state.settings.autoSwitchOnLimit
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                ToggleSwitch(title: "自动切号", value: Binding(
                    get: { state.settings.autoSwitchOnLimit },
                    set: { value in state.updatePolicy { $0.autoSwitchOnLimit = value } }))
                Text(enabled ? "由 Antigravity 按此策略判断，优先切至官方号" : "开启后由 Antigravity 读取本页策略自主切号")
            }
            VStack(alignment: .leading, spacing: 10) {
                Hairline()
                thresholds
                Hairline()
                floors
                Hairline()
                fallback
            }.disabled(!enabled).opacity(enabled ? 1 : 0.45)
        }.ui(11, .regular, Theme.control).lineLimit(1)
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 14)
            .frame(width: Self.width).floatingPanel()
    }

    private var thresholds: some View {
        VStack(spacing: 7) {
            HStack {
                Text("切号阈值").ui(12.5, .medium)
                Spacer()
                Text(threshold.wrappedValue == 0 ? "0% 仅在耗尽时切号" : "任一窗口达到下限即切")
            }
            HStack(spacing: 10) {
                InsetSeg(items: Self.presets.map { "\($0)%" }, selected: Binding(
                    get: { Self.presets.firstIndex(of: threshold.wrappedValue) ?? -1 },
                    set: { threshold.wrappedValue = Self.presets[$0] }), itemWidth: 52)
                WorkbenchTextField("切号阈值", percent: threshold, height: 28)
                    .frame(width: 58).controlID("auto-threshold")
            }
        }
    }

    private var floors: some View {
        let cards = state.list.saved
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("单账号额度下限").ui(12.5, .medium)
                Spacer()
                if state.settings.accountQuotaFloors.isEmpty {
                    Text("默认 0%（跟随全局）")
                } else {
                    ActionButton("全部清零", height: 20) {
                        state.updatePolicy { $0.accountQuotaFloors = [:] }
                    }.padding(.trailing, -7)
                }
            }.frame(height: 20)
            Group {
                if cards.isEmpty {
                    Text("保存官方账号后，可在这里设置下限").frame(maxWidth: .infinity, minHeight: 42)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(cards) { card in
                                account(card).frame(height: 42)
                            }
                        }.padding(.horizontal, 12)
                    }.scrollBounceBehavior(.basedOnSize).frame(height: CGFloat(min(cards.count, 4)) * 42)
                }
            }.insetWell(radius: 8).hairline(radius: 8)
            Text("按全局与单号较高值保护，AI 选号时跳过未达标账号").ui(10.5, .regular, Theme.control)
        }
    }

    private func account(_ card: LoginCard) -> some View {
        let windows = card.readings(at: state.now)
        func reading(_ seconds: Int) -> String {
            windows.first { $0.seconds == seconds }.map { Display.percent($0.remaining) } ?? "—"
        }
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(card.email).ui(12, .medium).help(card.email)
                    if card.current { RelayIdentity.current("当前") }
                }
                Text("\(card.plan) · 5h \(reading(18000)) · 7d \(reading(604800))")
            }
            Spacer(minLength: 0)
            WorkbenchTextField(card.email + " 额度下限", percent: Binding(
                get: { state.settings.floor(for: card.id) },
                set: { value in state.updatePolicy { $0.accountQuotaFloors[card.id] = value } }
            ), emphasize: true).frame(width: 56).controlID("auto-floor-" + card.id)
        }
    }

    private var fallback: some View {
        let relay = state.fallbackRelay
        return VStack(alignment: .leading, spacing: 1) {
            ToggleSwitch(title: "官方耗尽时中转兜底", value: Binding(
                get: { state.settings.fallbackToRelay },
                set: { value in state.updatePolicy { $0.fallbackToRelay = value } }))
            Text(relay.map { "首选直连站 \($0.name) · 仅限额失败时新开衔接对话" } ?? "暂无可用的直连中转站")
        }.disabled(relay == nil)
    }
}
