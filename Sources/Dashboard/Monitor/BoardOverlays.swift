import SwiftUI
import Instrument
import WorkbenchCore

struct BoardWelcomeCard: View {
    let state: BoardState

    var body: some View {
        let items = state.snapshot.unreadToday
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 7) {
                Capsule().fill(BoardPalette.amber).frame(width: 8, height: 8)
                Text("早安 · \(BoardClock.shortLabel(state.snapshot.today, today: "")) 03:00 已完成昨夜采集")
                    .ui(12, .medium, Theme.control)
                Spacer()
                ActionButton("", icon: "xmark") { state.dismissWelcome() }.controlLabel("关闭晨间简报")
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("昨夜为你往画布钉了 \(items.count) 个新点").ui(19, .semibold, Theme.ink)
                Text("已分析\(state.snapshot.environments.joined(separator: "与"))昨日 00:00–24:00 日志，并预生成 UI 改版图与后端改造概念图。")
                    .ui(12.5, .regular, Theme.control)
            }
            HStack(spacing: 10) {
                ForEach(items.prefix(3)) { entry in
                    previewTile(entry)
                }
                if items.count > 3 {
                    Button { state.dismissWelcome() } label: {
                        Text("+\(items.count - 3)").ui(14, .semibold, Theme.control)
                            .frame(width: 44, height: 112).surfaceCard(radius: 10)
                    }.buttonStyle(.plain).focusEffectDisabled()
                }
            }
            Hairline()
            HStack {
                Text("每天首次更新进入时展示一次").ui(11.5, .regular, Theme.muted)
                Spacer()
                ActionButton("先看往期沉淀", kind: .outline) {
                    state.dismissWelcome()
                    state.tab = 1
                }
                ActionButton("走进画布查看 →", kind: .primary) {
                    state.dismissWelcome()
                }.controlID("board-welcome-enter")
            }
        }
        .padding(22).frame(width: 590)
        .surfaceCard(radius: 14).contentShape(Rectangle())
        .controlID("board-welcome-card")
    }

    private func previewTile(_ entry: BoardPinEntry) -> some View {
        let pin = entry.pin
        let wash = pin.kind == .frontend ? WorkState.needsYou.wash : BoardPalette.indigoWash
        let ink = pin.kind == .frontend ? WorkState.needsYou.ink : BoardPalette.indigoInk
        return Button { state.openPin(entry.id) } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(pin.kind.label) · \(pin.environment)").ui(10.5, .medium, ink)
                    .padding(.horizontal, 7).frame(height: 20).insetWell(radius: 5, color: wash)
                Text(pin.title).ui(12.5, .semibold, Theme.ink).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 0)
                Text(pin.summary.isEmpty ? pin.evidence : pin.summary)
                    .ui(11, .regular, Theme.muted).lineLimit(1)
            }
            .padding(11).frame(maxWidth: .infinity, minHeight: 112, maxHeight: 112, alignment: .topLeading)
            .surfaceCard(radius: 10).contentShape(Rectangle())
        }.buttonStyle(.plain).focusEffectDisabled()
    }
}

struct BoardCollectorCard: View {
    @Bindable var state: BoardState
    private let presets = ["昨晚全天（00:00–24:00）", "今日至今（00:00–当前）", "近 6 小时实时日志"]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("选时段即刻采集").ui(13.5, .semibold, Theme.ink)
            HStack(spacing: 6) {
                ForEach(state.snapshot.environments, id: \.self) { env in
                    let on = state.collectEnvs.contains(env)
                    Button { toggle(&state.collectEnvs, env) } label: {
                        HStack(spacing: 4) {
                            if on { Image(systemName: "checkmark").ui(10, .semibold, Theme.ink) }
                            Text(env).ui(12, on ? .medium : .regular, on ? Theme.ink : Theme.control)
                        }
                        .padding(.horizontal, 9).frame(height: 26)
                        .insetWell(radius: 7, color: on ? Theme.selection : Theme.inset)
                    }.buttonStyle(.plain).focusEffectDisabled()
                }
            }
            Hairline()
            VStack(alignment: .leading, spacing: 6) {
                ForEach(presets, id: \.self) { win in
                    let on = state.collectWindows.contains(win)
                    Button { toggle(&state.collectWindows, win) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: on ? "checkmark.square.fill" : "square")
                                .ui(13, .medium, on ? Theme.ink : Theme.muted)
                            Text(win).ui(12.5, .regular, Theme.ink)
                            Spacer()
                        }.frame(height: 24).contentShape(Rectangle())
                    }.buttonStyle(.plain).focusEffectDisabled()
                }
                WorkbenchTextField("自定义时间段（如：12/28 14:00–20:00）", text: $state.customWindow, height: 28)
            }
            Text("每日 03:00 自动定时采集 · 仅只读脱敏拉取").ui(11, .regular, Theme.muted)
                ActionButton("发给 Antigravity 立即采集上板 ↗", kind: .primary, height: 32) {
                    state.triggerCollect()
                }.controlID("board-collect-submit")
        }
        .padding(16).frame(width: 300).floatingPanel(radius: 12).contentShape(Rectangle())
        .controlID("board-collector-card")
    }

    private func toggle(_ list: inout [String], _ value: String) {
        if let idx = list.firstIndex(of: value) { list.remove(at: idx) } else { list.append(value) }
    }
}

struct BoardArchiveView: View {
    let state: BoardState
    let openPipeline: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                sourceStrip
                HStack(alignment: .top, spacing: 14) {
                    archiveColumn("已上线成果", count: state.snapshot.completedArchive.count, tint: Theme.done) {
                        ForEach(state.snapshot.completedArchive) { entry in
                            archiveCard(entry, actionTitle: "看流水线") { openPipeline(entry.pin.linkedTaskID) }
                        }
                    }
                    archiveColumn("未看自然渐沉", count: state.snapshot.fadedArchive.count, tint: Theme.control) {
                        ForEach(state.snapshot.fadedArchive) { entry in
                            archiveCard(entry, detail: "\(entry.ageDays) 天未看 · 渐沉", actionTitle: "捞起") {
                                state.restore(entry.pin)
                            }
                        }
                    }
                    archiveColumn("已不同意 · 避坑记忆", count: state.snapshot.declinedArchive.count, tint: Theme.muted) {
                        ForEach(state.snapshot.declinedArchive) { entry in
                            let reason = entry.pin.declinedReason.isEmpty ? "未填写理由" : "理由：" + entry.pin.declinedReason
                            archiveCard(entry, detail: reason, actionTitle: "反悔重启") {
                                state.restore(entry.pin)
                            }
                        }
                    }
                }
            }
            .padding(20).frame(maxWidth: Theme.maxPageWidth, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Theme.canvas)
    }

    private var sourceStrip: some View {
        let last = state.snapshot.lastCompletedRun
        let summary = last.map { "上次完成：\($0.day)（新增 \($0.pinCount) 个点）" } ?? "尚未执行首次线上采集"
        return HStack(spacing: 12) {
            Capsule().fill(BoardPalette.teal).frame(width: 7, height: 7)
            Text("定时监测 · 每日 03:00").ui(12.5, .semibold, Theme.ink)
            Text(state.snapshot.environments.joined(separator: " · ")).ui(12, .regular, Theme.control)
            Spacer()
            Text(summary).ui(12, .regular, Theme.muted)
        }
        .padding(.horizontal, 14).frame(height: 40).surfaceCard(radius: 10)
    }

    private func archiveColumn<Content: View>(_ title: String, count: Int, tint: Color,
                                              @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(title).ui(13, .semibold, Theme.ink)
                Text("· \(count)").ui(12, .medium, tint)
            }
            if count == 0 {
                Text("暂无记录").ui(12, .regular, Theme.muted)
                    .frame(maxWidth: .infinity, minHeight: 72).insetWell(radius: 9, color: Theme.inset)
            } else {
                content()
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .topLeading)
        .insetWell(radius: 12, color: Theme.grouped).hairline(radius: 12)
    }

    private func archiveCard(_ entry: BoardPinEntry, detail: String = "", actionTitle: String,
                             action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("\(entry.pin.environment) · \(entry.pin.day)").ui(11, .regular, Theme.muted)
                Spacer()
                ActionButton(actionTitle, kind: .ghost, height: 22, action: action)
            }
            Text(entry.pin.title).ui(12.5, .semibold, Theme.ink).lineLimit(2)
            if !detail.isEmpty {
                Text(detail).ui(11.5, .regular, Theme.control).lineLimit(2)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .insetWell(radius: 6, color: Theme.inset)
            }
        }
        .padding(11).surfaceCard(radius: 10)
    }
}
