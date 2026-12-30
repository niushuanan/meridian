import SwiftUI
import Instrument
import WorkbenchCore

struct BoardView: View {
    @Bindable var state: BoardState
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(page: .board) { compact in
                ActionButton("早报", icon: "sun.max", kind: .outline, height: 26, action: state.showBrief)
                    .controlID("board-brief")
                Spacer(minLength: 4)
                if state.snapshot.hasHistory {
                    BoardDateControl(state: state, compact: compact)
                }
                SelectMenu(value: state.environment, options: [SelectOption("", "全部环境")] +
                           state.snapshot.environments.map { SelectOption($0, $0) }, maxWidth: compact ? 126 : 190) {
                    state.environment = $0
                }.controlID("board-env-filter")
                ActionButton("已避坑", kind: state.tool == .memories ? .outline : .ghost) {
                    state.toggle(.memories)
                }.controlID("board-memories")
                ActionButton("采集", icon: "plus", kind: .outline) {
                    state.toggle(.collector)
                }.controlID("board-collect-trigger")
            }
            GeometryReader { area in
                ZStack(alignment: .topTrailing) {
                    BoardCanvasView(state: state)
                    BoardReviewLayer(state: state, size: area.size)
                    if let tool = state.tool {
                        Color.clear.contentShape(Rectangle()).onTapGesture { state.tool = nil }
                            .accessibilityHidden(true)
                        Group {
                            switch tool {
                            case .memories: BoardMemories(state: state)
                            case .collector: BoardCollectorCard(state: state)
                            }
                        }.padding(.top, 8).padding(.trailing, 20)
                            .transition(reduced ? .identity : .opacity)
                    }
                }
                .frame(width: area.size.width, height: area.size.height)
                .clipped()
                .animation(reduced ? nil : .easeOut(duration: 0.15), value: state.tool)
                .overlay(alignment: .bottom) {
                    if !state.notice.isEmpty {
                        Text(state.notice).ui(12, .medium, state.noticeError ? Theme.failed : Theme.ink)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .floatingPanel(radius: 16).padding(.bottom, 24).allowsHitTesting(false)
                    }
                }
            }
        }
        .background(Theme.canvas)
    }
}

private struct BoardDateControl: View {
    let state: BoardState
    let compact: Bool

    var body: some View {
        let snap = state.snapshot
        let day = state.selectedDay ?? snap.today
        let canBack = state.selectedDay == nil ? snap.hasHistory : day > snap.earliestDay
        let canForward = state.selectedDay != nil && day < snap.today
        let options = snap.historyDays.map { date in
            SelectOption(date, BoardClock.shortLabel(date, today: snap.today))
        } + [SelectOption("", "近 7 天")]
        let trigger = state.selectedDay.map {
            compact ? BoardClock.compactLabel($0, today: snap.today) : BoardClock.shortLabel($0, today: snap.today)
        } ?? "近 7 天"
        HStack(spacing: 1) {
            ActionButton("", icon: "chevron.left") {
                state.selectDay(BoardClock.shifted(day, by: -1))
            }.controlLabel("前一天").disabled(!canBack)
            SelectMenu(value: state.selectedDay ?? "", options: options, maxWidth: compact ? 92 : 128,
                       triggerTitle: trigger) { value in
                state.selectDay(value.isEmpty ? nil : value)
            }.controlID("board-date-menu")
            ActionButton("", icon: "chevron.right") {
                state.selectDay(BoardClock.shifted(day, by: 1))
            }.controlLabel("后一天").disabled(!canForward)
        }.controlID("board-dates")
    }
}

private struct BoardReviewLayer: View {
    let state: BoardState
    let size: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let inset: CGFloat = size.width < 840 ? 14 : 26
        let top: CGFloat = size.height < 630 ? 64 : 104
        let usable = size.height - top - BoardPlacement.bottom
        let briefWidth = min(350, size.width * 0.35)
        let left = state.briefOpen ? briefWidth + 2 * inset : inset
        let width = min(560, size.width - left - inset)
        let start = min(38, max(0, usable - 440))
        let span = max(0, usable - 276 - start)
        let slots = state.reviews.map(\.slot).max() ?? 0
        let step = min(85, span / CGFloat(max(2, slots)))
        ZStack(alignment: .topLeading) {
            if state.briefOpen {
                BoardBrief(state: state)
                    .frame(width: briefWidth, height: usable)
                    .offset(x: inset, y: top)
                    .transition(reduced ? .identity : .opacity)
            }
            ForEach(state.reviews) { review in
                if let entry = state.snapshot.entries.first(where: { $0.id == review.id }) {
                    let x = state.briefOpen ? left : (size.width - width) / 2
                    let shift = start + CGFloat(review.slot) * step
                    let inset = review.slot.isMultiple(of: 2) ? CGFloat(14) : 0
                    let origin = CGPoint(x: x + inset, y: top + shift)
                    BoardPinSheet(state: state, entry: entry, viewport: size, origin: origin,
                                  width: width - 2 * inset, maxHeight: usable - shift)
                        .transition(reduced ? .identity : .opacity.combined(with: .offset(y: 8)))
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .animation(reduced ? nil : .easeOut(duration: 0.15), value: state.briefOpen)
        .animation(reduced ? nil : .easeOut(duration: 0.14), value: state.reviews.count)
    }
}
