import SwiftUI

struct TourOverlay: View {
    let model: Workspace
    private var tour: TourState { model.tour }

    var body: some View {
        ZStack {
            if let demo = tour.showcase {
                WorkbenchCanvas(model: demo)
                    .environment(demo)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            Theme.ink.opacity(0.26)
                .contentShape(Rectangle()).onTapGesture {}
                .accessibilityHidden(true).scrollTargetFrame("tour-shade")
            switch tour.phase {
            case .inactive: EmptyView()
            case .welcome: TourWelcome(tour: tour)
            case .spotlight(let index):
                TourStage(tour: tour, index: index)
                    .frame(maxWidth: 560).fixedSize(horizontal: false, vertical: true)
                    .controlID("tour-callout")
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            case .finale: TourFinale(model: model)
            }
        }
        .onAppear {
            if let window = NSApp.keyWindow, (window.delegate as? DashboardWindow)?.model === model {
                SelectSurface.current(in: window)?.dismiss()
            }
        }
        .controlID("tour-overlay")
    }
}
