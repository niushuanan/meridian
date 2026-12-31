import SwiftUI

struct TourStepCard: View {
    let model: Workspace
    let step: TourStep
    let index: Int
    let total: Int
    let pointerEdge: TourPointer.Edge
    let pointerOffset: CGFloat

    private var tour: TourState { model.tour }
    private var nextLabel: String {
        let stations = tour.stations
        if index + 1 < stations.count {
            return "下一步 · " + stations[index + 1].shortLabel
        }
        return "完成启动，进入工作台"
    }

    var body: some View {
        let pageText = "\(index + 1) / \(total)"
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                Text(pageText).ui(12, .medium, Theme.control).monospacedDigit().scrollTargetFrame(pageText)
                TourStepDashes(current: index + 1, total: total)
                Spacer(minLength: 0)
                TourClose(tour: tour)
            }
            Text(step.title)
                .ui(17, .semibold)
                .fixedSize(horizontal: false, vertical: true)
                .scrollTargetFrame("tour-title")
            TourStepIllustration(step: step, model: model)
            formContent
            HStack(spacing: 8) {
                ActionButton("上一步", kind: .outline, height: 30, action: tour.back)
                    .help("上一步  ←").controlID("tour-back")
                if index + 1 < total {
                    ActionButton(step.skipLabel, height: 30) { tour.next() }
                        .controlID("tour-skip-step")
                }
                Spacer(minLength: 4)
                ActionButton(nextLabel, kind: .primary, height: 32, radius: 8, action: tour.next)
                    .help("继续  → 或回车").controlID("tour-next")
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .floatingPanel(radius: 16)
        .overlay(alignment: pointerEdge == .top ? .top : .leading) {
            TourPointer(edge: pointerEdge)
                .offset(x: pointerEdge == .top ? pointerOffset : -9,
                        y: pointerEdge == .top ? -9 : pointerOffset)
        }
    }

    @ViewBuilder private var formContent: some View {
        switch step {
        case .commander: TourCommanderForm(model: model)
        case .overview: TourOverviewForm(model: model)
        case .accounts: TourAccountsForm(model: model)
        case .monitor: TourMonitorForm(model: model)
        case .pipeline: TourPipelineForm(model: model)
        }
    }
}
