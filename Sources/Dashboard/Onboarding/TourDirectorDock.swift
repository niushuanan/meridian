import SwiftUI

struct TourDirectorDock: View {
    let tour: TourState
    let demo: TourShowcase

    var body: some View {
        let stations = tour.stations
        let current = stations.firstIndex(of: demo.target) ?? 0
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                ForEach(stations.indices, id: \.self) { index in
                    let title = demo.model.title(for: stations[index].page)
                    Button { tour.visit(index) } label: {
                        GeometryReader { bar in
                            let amount = index < current ? 1 : index > current ? 0 : demo.reduced ? 1 : demo.elapsed / demo.director.duration
                            ZStack(alignment: .leading) {
                                Theme.segTrack
                                Theme.graphite.frame(width: bar.size.width * amount)
                            }.frame(height: 2).frame(maxHeight: .infinity)
                        }.frame(height: 12).contentShape(Rectangle())
                    }.accessibilityLabel(title).help(title).controlID("tour-step-\(index)")
                        .accessibilityAddTraits(index == current ? .isSelected : [])
                }
            }
            HStack(spacing: 7) {
                Text(String(format: "%02d / %02d", current + 1, stations.count))
                    .ui(12, .medium, Theme.control).monospacedDigit()
                Text(demo.model.title(for: demo.target.page)).ui(14, .semibold).lineLimit(1)
                if !demo.reduced {
                    Button { demo.togglePause() } label: {
                        Image(systemName: demo.paused ? "play.fill" : "pause.fill")
                            .ui(12, .regular, Theme.control)
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .controlID("tour-pause")
                    .accessibilityLabel(demo.paused ? "继续" : "暂停")
                    .help("空格键暂停或继续")
                }
                Spacer(minLength: 4)
                if !demo.reduced {
                    ActionButton("重播", icon: "arrow.counterclockwise", height: 26) { tour.visit(current) }
                        .controlID("tour-replay")
                }
                ActionButton("上一步", height: 26, action: tour.back).controlID("tour-back")
                ActionButton("跳过", height: 26) { tour.dismiss() }.controlID("tour-skip")
                ActionButton(current + 1 == stations.count ? "完成导览" : "下一步",
                             kind: .primary, height: 28, action: tour.next).controlID("tour-next")
            }
            Text(demo.beat.subtitle).ui(13, .regular, Theme.ink2).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                .accessibilityLabel(demo.beat.subtitle)
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
        .floatingPanel(radius: 14)
    }
}
