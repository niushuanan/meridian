import SwiftUI

enum TourCue: String {
    case scope, addFolder, hero, send, pipeline, chart, grid, finding, handle, environment, manage
    case review, proof, closeProof, closeDrawer, harness, overrides, stages
    case month = "30 天", clients = "按客户端", projects = "项目车间"
}

private enum TourShowcaseKey: EnvironmentKey {
    static let defaultValue: TourShowcase? = nil
}

extension EnvironmentValues {
    var tourShowcase: TourShowcase? {
        get { self[TourShowcaseKey.self] }
        set { self[TourShowcaseKey.self] = newValue }
    }
    var tourShowcasing: Bool { tourShowcase != nil }
}

extension View {
    @ViewBuilder func tourCue(_ cue: TourCue?) -> some View {
        if let cue { modifier(CueMarker(cue: cue)) } else { self }
    }
}

// The SwiftUI pages each have a native host. Measure in that host's canvas, never in screen coordinates.
private struct CueMarker: ViewModifier {
    let cue: TourCue?
    @Environment(\.tourShowcase) private var demo

    func body(content: Content) -> some View {
        if let demo, let cue {
            content.onGeometryChange(for: CGRect.self) { $0.frame(in: .named("tour-canvas")) } action: {
                demo.cues[cue] = $0
            }
        } else { content }
    }
}
