import SwiftUI
import Instrument
import WorkbenchCore

struct BoardCanvasView: View {
    let state: BoardState
    @Environment(Workspace.self) private var workspace

    var body: some View {
        GeometryReader { area in
            let entries = state.canvasEntries
            let run = state.snapshot.inspection(day: state.selectedDay, environment: state.environment)
            ZStack(alignment: .bottom) {
                BoardPalette.canvas.overlay {
                    Canvas { context, size in
                        var grid = Path()
                        for y in stride(from: 10, to: size.height, by: 21) {
                            for x in stride(from: 10, to: size.width, by: 21) {
                                grid.addEllipse(in: CGRect(x: x, y: y, width: 2, height: 2))
                            }
                        }
                        context.fill(grid, with: .color(Theme.control.opacity(0.12)))
                    }.allowsHitTesting(false)
                }
                if state.briefOpen || !entries.isEmpty || run?.status == "running" || run?.status == "failed" {
                    ScrollView(.vertical) {
                        ZStack(alignment: .topLeading) {
                            if !state.briefOpen {
                                BoardCards(state: state, entries: entries, viewport: area.size)
                            }
                            anchor(run).padding(.leading, 26).padding(.top, 24)
                        }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .id((state.selectedDay ?? "") + "|" + state.environment)
                } else {
                    BoardQuietState(state: state, width: area.size.width)
                }
                BoardDates(state: state).padding(.bottom, 18)
            }
        }
    }

    private func anchor(_ run: BoardRun?) -> some View {
        let status = workspace.agentName + " · " + inspectionStatus(run)
        let failed = run?.status == "failed"
        return HStack(spacing: 9) {
            SpriteView(size: 24, poster: 0)
            Text(status).ui(13, .regular, Theme.muted).lineLimit(1).scrollTargetFrame(status)
            if failed {
                ActionButton("选时段补采", icon: "plus", kind: .outline, height: 26) { state.toggle(.collector) }
            }
        }
        .controlID(failed ? "board-failed" : run?.status == "running" ? "board-inspecting" : "board-anchor")
    }

    private func inspectionStatus(_ run: BoardRun?) -> String {
        guard let run else { return "自动守护中" }
        if run.status == "running" { return "正在巡检…" }
        if run.status == "failed" { return "巡检失败" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = BoardClock.zone
        let time = calendar.dateComponents([.hour, .minute], from: run.finishedAt ?? run.startedAt)
        return String(format: "%02d:%02d 巡检完成", time.hour ?? 0, time.minute ?? 0)
    }
}

private struct BoardQuietState: View {
    let state: BoardState
    let width: CGFloat
    @Environment(Workspace.self) private var workspace
    @State private var pointer: CGPoint?
    @State private var spriteCenter: CGPoint?
    @State private var hovered = false
    @GestureState private var pressed = false

    var body: some View {
        let day = state.selectedDay.map { BoardClock.shortLabel($0, today: "") } ?? "近 7 天"
        let collecting = state.tool == .collector
        let period = state.selectedDay == nil ? "近 7 天" : "当日"
        let message = "\(workspace.agentName) 未在\(period)捕获明显异常或慢等待。"
        let visible = workspace.page == .board && workspace.delivery.windowVisible
        ZStack {
            VStack(alignment: .leading, spacing: 15) {
                SpriteView(size: 112, phase: .idle, pointer: pointer, hovered: hovered, pressed: pressed,
                           visible: visible, poster: workspace.agent.poster)
                    .background {
                        RadialGradient(colors: [BoardPalette.tint(.ux).opacity(0.24), .clear],
                                       center: .center, startRadius: 36, endRadius: 114)
                            .frame(width: 232, height: 232)
                            .allowsHitTesting(false)
                    }
                    .onGeometryChange(for: CGPoint.self) { proxy in
                        let rect = proxy.frame(in: .named("board-quiet-area"))
                        return CGPoint(x: rect.midX, y: rect.midY)
                    } action: { spriteCenter = $0 }
                    .onHover { hovered = $0 }
                    .gesture(DragGesture(minimumDistance: 0).updating($pressed) { _, value, _ in value = true })
                    .controlID("board-quiet-sprite")
                    .padding(.bottom, 26)
                Text(day + " 风平浪静").ui(20, .semibold)
                Text(message).ui(13.5, .regular, Theme.control).fixedSize(horizontal: false, vertical: true)
                    .scrollTargetFrame(message)
                Text("自动守护中 · 明日 03:00 巡检").ui(12, .medium, Theme.ink2)
                    .padding(.horizontal, 10).padding(.vertical, 5).background(Theme.pill, in: Capsule())
                ActionButton("选时段补采", icon: "plus", kind: .outline, height: 30) {
                    state.toggle(.collector)
                }.controlID("board-quiet-collect").padding(.top, 5)
            }
            .frame(width: min(370, width - 410), alignment: .leading)
            .padding(.trailing, collecting ? min(368, width - 396) : 0)
            .padding(.bottom, 44).controlID("board-quiet")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .coordinateSpace(name: "board-quiet-area")
        .onContinuousHover { phase in
            if case .active(let location) = phase, let center = spriteCenter, state.tool == nil {
                pointer = CGPoint(x: location.x - center.x, y: location.y - center.y)
            } else { pointer = nil }
        }
        .onChange(of: state.tool) { _, tool in
            if tool != nil { pointer = nil; hovered = false }
        }
    }
}

private struct BoardDates: View {
    let state: BoardState

    var body: some View {
        let today = state.snapshot.today
        let day = state.selectedDay ?? today
        let days = state.snapshot.recentDays(including: day)
        let titles = days.map { BoardClock.shortLabel($0, today: today) } + ["近 7 天"]
        let selection = Binding<Int>(get: {
            state.selectedDay.flatMap { days.firstIndex(of: $0) } ?? days.count
        }, set: { index in
            state.selectDay(index < days.count ? days[index] : nil)
        })
        HStack(spacing: 2) {
            ActionButton("", icon: "chevron.left") {
                state.selectDay(BoardClock.shifted(day, by: -1))
            }.controlLabel("前一天")
            InsetSeg(items: titles, selected: selection) { index in
                if index == days.count {
                    ActionButton("", icon: "chevron.right") {
                        state.selectDay(BoardClock.shifted(day, by: 1))
                    }.controlLabel("后一天").disabled(day >= today)
                    Hairline(axis: .vertical, color: Theme.line).frame(height: 14).padding(.horizontal, 5)
                }
            }
        }
        .padding(5).insetWell(radius: 11, color: Theme.pill)
        .hairline(radius: 11).controlID("board-dates")
    }
}

private struct BoardCards: View {
    let state: BoardState
    let entries: [BoardPinEntry]
    let viewport: CGSize
    @State private var frames = [String: CGRect]()

    var body: some View {
        let placement = BoardPlacement(viewport: viewport, count: entries.count)
        BoardCardLayout(placement: placement, pins: entries.map(\.pin)) {
            ForEach(entries) { entry in
                BoardCanvasCard(entry: entry) {
                    state.openPin(entry.id)
                } drop: { translation in
                    guard let frame = frames[entry.id] else { return }
                    let others = frames.compactMap { $0.key == entry.id ? nil : $0.value }
                    state.movePin(entry.id, to: placement.drop(frame, translation: translation, among: others))
                }
            }
        }
        .coordinateSpace(name: "board-content")
        .onPreferenceChange(BoardFrames.self) { frames = $0 }
    }
}

private struct BoardFrames: PreferenceKey {
    static let defaultValue = [String: CGRect]()
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, rect in rect }
    }
}

private struct BoardCardLayout: Layout {
    let placement: BoardPlacement
    let pins: [BoardPin]

    func makeCache(subviews: Subviews) -> [CGRect] { [] }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGRect]) -> CGSize {
        let sizes = subviews.enumerated().map { i, item in
            let width = placement.width(for: pins[i])
            let height = item.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            return CGSize(width: width, height: ceil(height))
        }
        cache = placement.frames(pins: pins, sizes: sizes)
        let end = (cache.map(\.maxY).max() ?? 0) + BoardPlacement.bottom
        return CGSize(width: placement.viewport.width, height: max(end, placement.viewport.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGRect]) {
        for (item, frame) in zip(subviews, cache) {
            item.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: .init(frame.size))
        }
    }
}

private struct BoardCanvasCard: View {
    let entry: BoardPinEntry
    let open: () -> Void
    let drop: (CGSize) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var drag: CGSize = .zero

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            let title = entry.pin.title
            ViewThatFits(in: .horizontal) {
                Text(title).fixedSize()
                if let comma = title.firstIndex(of: "，") {
                    Text(title[..<comma] + "\n" + title[title.index(after: comma)...]).fixedSize()
                }
                Text(title).fixedSize(horizontal: false, vertical: true)
            }.ui(15, .semibold).lineSpacing(3)
            BoardLabels(entry: entry, limit: entry.deliveryLabel == nil ? 3 : 2, showDelivery: true)
        }
        .padding(17)
        .frame(maxWidth: .infinity, minHeight: 134, alignment: .leading)
        .boardSurface(entry.pin.kind)
        .controlID("board-pin-" + entry.id)
        .accessibilityAddTraits(.isButton).accessibilityAction { open() }
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                let delta = value.translation
                if drag != .zero || hypot(delta.width, delta.height) >= 4 { drag = delta }
            }
            .onEnded { value in
                guard drag != .zero else { open(); return }
                withAnimation(reduced ? nil : .spring(duration: 0.27, bounce: 0.12)) {
                    drag = .zero
                    drop(value.translation)
                }
            })
        .offset(drag)
        .background {
            GeometryReader { area in
                Color.clear.preference(key: BoardFrames.self, value: [entry.id: area.frame(in: .named("board-content"))])
            }
        }
        .zIndex(drag == .zero ? 0 : 1)
    }
}
