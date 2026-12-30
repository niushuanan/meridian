import SwiftUI
import Instrument

struct TourOverlay: View {
    let model: Workspace
    let preferences: TourAnchorKey.Value
    private var tour: TourState { model.tour }

    var body: some View {
        GeometryReader { area in
            let frames = preferences.reduce(into: [TourTarget: CGRect]()) { $0[$1.target] = area[$1.bounds] }
            ZStack {
                if let target = tour.target {
                    let hole = frames[target] ?? .zero
                    SpotlightBackdrop(hole: hole)
                    shield
                    if !hole.isEmpty {
                        callout(target, hole: hole, height: area.size.height)
                    }
                } else {
                    Theme.canvas.opacity(0.78)
                    shield
                    if tour.phase == .welcome { TourWelcome(tour: tour) }
                    if tour.phase == .finale { TourFinale(model: model) }
                }
            }
            .onChange(of: frames, initial: true) { tour.measure(frames) }
            .onAppear {
                if let window = NSApp.keyWindow, (window.delegate as? DashboardWindow)?.model === model {
                    SelectSurface.current(in: window)?.dismiss()
                    window.makeFirstResponder(nil)
                }
            }
        }.controlID("tour-overlay")
    }

    // The cutout changes only what is drawn. The whole surface still consumes input.
    private var shield: some View {
        Color.clear.contentShape(Rectangle()).onTapGesture {}.accessibilityHidden(true)
    }

    private func callout(_ target: TourTarget, hole: CGRect, height: CGFloat) -> some View {
        let stations = tour.stations
        let step = (stations.firstIndex(of: target) ?? 0) + 1
        let next = step == stations.count ? "完成导览" : "下一步 · " + model.title(for: stations[step].page)
        let top = max(12, min(hole.midY - 30, height - 192))
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text("\(step) / \(stations.count)").ui(13, .medium)
                TourStepIndicator(current: step, total: stations.count)
                Spacer()
                TourClose(tour: tour)
            }
            Text(model.title(for: target.page)).ui(19, .semibold)
            Text(target.description(for: model.agent.recorder.binding)).ui(14, .regular, Theme.ink2).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack {
                ActionButton("", icon: "chevron.left", action: tour.back)
                    .accessibilityLabel("上一步").controlID("tour-back")
                ActionButton("跳过") { tour.dismiss() }.controlID("tour-skip")
                Spacer()
                ActionButton(next, kind: .primary, height: 32, action: tour.next).controlID("tour-next")
            }
        }
        .padding(16).frame(width: 346, height: 180).floatingPanel(radius: 15)
        .background(alignment: .topLeading) {
            let y = min(162, max(18, hole.midY - top))
            Path { path in
                path.move(to: .init(x: 1, y: y - 9))
                path.addLine(to: .init(x: -9, y: y))
                path.addLine(to: .init(x: 1, y: y + 9))
            }.fill(Theme.canvas)
        }
        .controlID("tour-callout")
        .position(x: hole.maxX + 189, y: top + 90)
    }
}
