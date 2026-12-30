import SwiftUI

// The thumbnail and large preview both render the demonstration board, even on a direct jump to the pipeline.
struct TourProof: View {
    let demo: TourShowcase

    var body: some View {
        let state = demo.model.board
        GeometryReader { area in
            let ratio = min(area.size.width / 1000, area.size.height / 450)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 18) {
                    Text("监控看板").ui(15, .semibold)
                    Text("画布总览").ui(13, .medium, Theme.ink2)
                    Spacer()
                    Text("全部环境").ui(12.5, .medium, Theme.control)
                }
                .frame(height: 40).ruled()
                BoardGridTiles(state: state, entries: state.cards, columns: 3)
            }
            .padding(.horizontal, 24).frame(width: 1000, height: 450)
            .background(Theme.canvas).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .environment(\.tourShowcase, nil)
            .scaleEffect(ratio).position(x: area.size.width / 2, y: area.size.height / 2)
        }
    }
}
