import SwiftUI
import Instrument
import WorkbenchCore

struct BoardBriefHero: View {
    let state: BoardState
    let rows: [BoardPinEntry]
    let verified: Int
    let summary: String
    @Environment(Workspace.self) private var workspace

    private var conclusion: String {
        let high = rows.count { $0.pin.severity == .p0 }
        if high > 0 { return "发现 \(high) 项高危问题，建议优先处理" }
        if !rows.isEmpty { return "有 \(rows.count) 项发现等你审阅" }
        let active = state.cards.count(where: BoardGridFilter.active.includes)
        return active > 0 ? "已全部审阅，\(active) 项仍在跟进" : "全部发现已处理"
    }

    var body: some View {
        let ranked = rows.sorted { $0.pin.severity.rawValue < $1.pin.severity.rawValue }
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 9) {
                    Text(summary).ui(12.5, .medium, Theme.control)
                        .controlID("board-brief-summary").scrollTargetFrame(summary)
                    Text(conclusion).ui(22, .semibold).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    SpriteView(size: 24, poster: 0)
                    Text(workspace.agentName).ui(13, .semibold, Theme.ink2).lineLimit(1)
                }.scrollTargetFrame(workspace.agentName + " 每日简报")
            }
            stats
            if let first = ranked.first {
                VStack(spacing: 0) {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(ranked) { row in
                                BoardBriefRow(pin: row.pin) { state.openPin(row.id) }
                                Hairline()
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: 318).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 12) {
                    ForEach(BoardSeverity.allCases, id: \.rawValue) { priority in
                        let count = rows.count { $0.pin.severity == priority }
                        if count > 0 {
                            Text("\(priority.label)  \(count)").ui(12, .medium, priority.tone)
                                .controlID("board-brief-count-" + priority.rawValue)
                        }
                    }
                    Spacer()
                    ActionButton("进入画布", action: state.showGrid).controlID("board-brief-grid")
                    ActionButton("开始审阅", kind: .primary, height: 32) { state.openPin(first.id) }
                        .controlID("board-brief-enter")
                }
            } else {
                BoardResults(state: state, entries: state.cards)
            }
        }
        .padding(24).frame(maxWidth: 820, alignment: .leading)
        .surfaceCard(radius: 16)
        .controlID("board-brief-hero")
        .onChange(of: state.visible && !workspace.tourActive && state.snapshot.shouldShowWelcome &&
                  state.selectedDay == state.snapshot.today, initial: true) { state.markBriefSeen(duringTour: workspace.tourActive) }
        .padding(.horizontal, 32).padding(.vertical, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var stats: some View {
        let covered = state.snapshot.coverage(day: state.selectedDay, environment: state.environment)
        return HStack(spacing: 18) {
            stat(rows.count, "待审发现")
            Hairline(axis: .vertical)
            stat(covered, "覆盖环境")
            Hairline(axis: .vertical)
            stat(state.cards.count(where: BoardGridFilter.active.includes), "推进中")
            Hairline(axis: .vertical)
            stat(verified, "已验真解决").controlID("board-brief-verified")
        }
        .frame(height: 49).padding(.vertical, 18).ruled()
        .overlay(alignment: .top) { Hairline() }
    }

    private func stat(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).ui(12, .regular, Theme.control)
            Text(String(value)).ui(22, .semibold).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct BoardBriefRow: View {
    let pin: BoardPin
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(pin.severity.rawValue.uppercased()).ui(12, .semibold, pin.severity.tone).frame(width: 21)
                Text(pin.title).ui(14, .medium).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                let signal = pin.metrics.first.map { $0.value + " " + $0.label }
                    ?? pin.summary.components(separatedBy: " · ").first ?? ""
                if !signal.isEmpty {
                    Text(signal).ui(12, .medium, Theme.ink2).monospacedDigit()
                        .lineLimit(1).frame(width: 136, alignment: .trailing).help(signal)
                }
                Text(pin.environment).ui(12, .regular, Theme.control).lineLimit(1)
                    .frame(width: 96, alignment: .trailing)
            }
            .padding(.vertical, 12).frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .contentShape(Rectangle())
            .background(hover ? Theme.pill : .clear)
        }
        .buttonStyle(.plain).focusEffectDisabled().onHover { hover = $0 }
        .controlID("board-brief-" + pin.id)
    }
}
