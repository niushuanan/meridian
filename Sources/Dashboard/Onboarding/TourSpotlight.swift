import SwiftUI
import Instrument

struct TourAnchorKey: PreferenceKey {
    enum Target: Equatable {
        case commands, page(Page), toolbar
    }

    typealias Value = [(target: Target, bounds: Anchor<CGRect>)]
    static var defaultValue: Value { [] }

    static func reduce(value: inout Value, nextValue: () -> Value) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    func tourAnchor(_ target: TourAnchorKey.Target) -> some View {
        anchorPreference(key: TourAnchorKey.self, value: .bounds) { [(target, $0)] }
    }
}

struct SpotlightBackdrop: View {
    let hole: CGRect
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    var body: some View {
        Cutout(hole: hole)
            .fill(Theme.ink.opacity(0.20), style: FillStyle(eoFill: true))
            .animation(reducedMotion ? nil : .easeInOut(duration: 0.24), value: hole)
            .accessibilityHidden(true)
    }

    private struct Cutout: Shape {
        var hole: CGRect

        // SwiftUI interpolates the origin and size together, including on window resize.
        var animatableData: CGRect.AnimatableData {
            get { hole.animatableData }
            set { hole.animatableData = newValue }
        }

        func path(in rect: CGRect) -> Path {
            var path = Path(rect)
            if !hole.isEmpty {
                path.addPath(RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous).path(in: hole))
            }
            return path
        }
    }
}

struct TourStepIndicator: View {
    let current: Int
    let total: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<total, id: \.self) { index in
                Capsule().fill(index < current ? Theme.ink : Theme.segTrack)
                    .frame(width: 16, height: 3)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(current) 步，共 \(total) 步")
    }
}
