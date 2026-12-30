import SwiftUI
import Instrument
import WorkbenchCore

struct BoardBriefHero: View {
    let state: BoardState
    let rows: [BoardPinEntry]
    let verified: Int
    let summary: String
    @Environment(Workspace.self) private var workspace

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 15) {
                SpriteView(size: 36, poster: 0)
                VStack(alignment: .leading, spacing: 5) {
                    let title = workspace.agentName + " 每日简报"
                    Text(title).ui(20, .semibold).scrollTargetFrame(title)
                    Text(summary).ui(12.5, .regular, Theme.control)
                        .fixedSize(horizontal: false, vertical: true)
                        .controlID("board-brief-summary").scrollTargetFrame(summary)
                }
            }
            BoardWrap(spacing: 10) {
                ForEach(BoardSeverity.allCases, id: \.rawValue) { priority in
                    let count = rows.count { $0.pin.severity == priority }
                    badge(count, priority.label, priority.tone)
                        .controlID("board-brief-count-" + priority.rawValue)
                }
                badge(verified, "已验真解决", BoardPalette.sage)
                    .controlID("board-brief-verified")
            }
            if let first = rows.first {
                VStack(spacing: 0) {
                    Hairline()
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { row in
                                if row.id != first.id { Hairline() }
                                BoardBriefRow(pin: row.pin, collaboration: state.loopName(state.route(for: row.pin).collab)) { state.openPin(row.id) }
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: 280).fixedSize(horizontal: false, vertical: true)
                    Hairline()
                }
                ActionButton("进入轮盘审阅", kind: .primary, tint: Theme.ink, height: 32, radius: 8) { state.openPin(first.id) }
                    .controlID("board-brief-enter")
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(24).frame(maxWidth: 780, alignment: .leading)
        .surfaceCard(radius: 16)
        .controlID("board-brief-hero")
        .onChange(of: state.visible && !workspace.tourActive && state.snapshot.shouldShowWelcome &&
                  state.selectedDay == state.snapshot.today, initial: true) { state.markBriefSeen(duringTour: workspace.tourActive) }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func badge(_ count: Int, _ label: String, _ tone: Color) -> some View {
        HStack(spacing: 5) {
            Text("\(count)").ui(14, .semibold, tone)
            Text(label).ui(12.5, .medium, tone)
        }
        .padding(.horizontal, 12).frame(height: 31)
        .background(tone.opacity(0.09), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

private struct BoardBriefRow: View {
    let pin: BoardPin
    let collaboration: String
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(pin.severity.rawValue.uppercased()).ui(12.5, .semibold, pin.severity.tone)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        Text(pin.title).ui(14, .medium).fixedSize()
                        Spacer(minLength: 0)
                        HStack(spacing: 7) { labels }.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        Text(pin.title).ui(14, .medium).fixedSize(horizontal: false, vertical: true)
                        BoardWrap { labels }
                    }
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .insetWell(radius: Theme.rowRadius, color: hover ? Theme.inset : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled().onHover { hover = $0 }
        .controlID("board-brief-" + pin.id)
    }

    @ViewBuilder private var labels: some View {
        if !pin.environment.isEmpty { label(pin.environment) }
        label(collaboration)
        if !pin.prodAction.isEmpty { label("含线上动作", tone: Theme.waiting) }
    }

    private func label(_ text: String, tone: Color = Theme.ink2) -> some View {
        Text(text).ui(11.5, .regular, tone)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(tone.opacity(0.06), in: Capsule())
    }
}
