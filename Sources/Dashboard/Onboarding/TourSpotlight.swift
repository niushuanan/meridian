import SwiftUI

struct TourSpotEntry: Equatable {
    let id: String
    let anchor: Anchor<CGRect>
}

struct TourSpotKey: PreferenceKey {
    static let defaultValue = [TourSpotEntry]()
    static func reduce(value: inout [TourSpotEntry], nextValue: () -> [TourSpotEntry]) {
        value.append(contentsOf: nextValue())
    }
}

extension View {
    func tourSpot(_ id: String) -> some View {
        anchorPreference(key: TourSpotKey.self, value: .bounds) { [TourSpotEntry(id: id, anchor: $0)] }
    }
}

struct SpotlightHole: Equatable {
    let rect: CGRect
    let radius: CGFloat
}

struct SpotlightScrim: View {
    let holes: [SpotlightHole]
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        Cutout(holes: holes)
            .fill(Theme.ink.opacity(0.24), style: FillStyle(eoFill: true))
            .animation(reduced ? nil : .easeOut(duration: 0.2), value: holes)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .scrollTargetFrame("tour-shade")
    }

    private struct Cutout: Shape {
        var holes: [SpotlightHole]

        func path(in rect: CGRect) -> Path {
            var path = Path(rect)
            for hole in holes where !hole.rect.isEmpty {
                path.addPath(RoundedRectangle(cornerRadius: hole.radius, style: .continuous).path(in: hole.rect))
            }
            return path
        }
    }
}

struct TourStepDashes: View {
    let current: Int
    let total: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<total, id: \.self) { index in
                Capsule()
                    .fill(index < current ? Theme.ink : Theme.segTrack)
                    .frame(width: 18, height: 3.5)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(current) 步，共 \(total) 步")
    }
}

struct TourPointer: View {
    enum Edge { case top, left }
    let edge: Edge

    var body: some View {
        ZStack {
            Triangle(edge: edge).fill(Theme.canvas)
            Triangle(edge: edge).stroke(Theme.line, lineWidth: Theme.pixel)
        }
        .frame(width: edge == .top ? 18 : 10, height: edge == .top ? 10 : 18)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct Triangle: Shape {
        let edge: Edge
        func path(in rect: CGRect) -> Path {
            var path = Path()
            switch edge {
            case .top:
                path.move(to: CGPoint(x: 0, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.midX, y: 0))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            case .left:
                path.move(to: CGPoint(x: rect.maxX, y: 0))
                path.addLine(to: CGPoint(x: 0, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            }
            return path
        }
    }
}
