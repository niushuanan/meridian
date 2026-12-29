import SwiftUI
import MenuPanel

extension Binding where Value: CaseIterable & Equatable & Sendable {
    var choiceIndex: Binding<Int> {
        let values = Array(Value.allCases)
        return Binding<Int>(get: { values.firstIndex(of: wrappedValue) ?? 0 },
                            set: { wrappedValue = values[$0] })
    }
}

struct TracklessSeg: View {
    let items: [String]
    @Binding var selected: Int
    var counts: [Int?] = []
    var compact = false
    var height: CGFloat = 24
    var filled = false
    @Namespace private var slider
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        HStack(spacing: 2) {
            ForEach(items.indices, id: \.self) { i in
                SegmentChoice(title: items[i], count: counts.indices.contains(i) ? counts[i] : nil,
                              active: i == selected, compact: compact, height: height) { selected = i }
                    .background {
                        if i == selected { SegmentThumb(filled: filled).matchedGeometryEffect(id: "thumb", in: slider) }
                    }
            }
        }.fixedSize()
            .animation(reduced ? nil : .spring(duration: 0.27, bounce: 0.12), value: selected)
    }
}

struct InsetSeg: View {
    let items: [String]
    @Binding var selected: Int
    var compact = false
    var itemWidth: CGFloat?
    @Namespace private var slider
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                SegmentChoice(title: items[i], active: i == selected, compact: compact, width: itemWidth, height: 24) { selected = i }
                    .background {
                        if selected == i { SegmentThumb().matchedGeometryEffect(id: "thumb", in: slider) }
                    }
            }
        }.padding(2).insetWell(radius: 8, color: Theme.pill).fixedSize()
            .animation(reduced ? nil : .spring(duration: 0.27, bounce: 0.12), value: selected)
    }
}

private struct SegmentThumb: View {
    var filled = false
    var body: some View {
        RoundedRectangle(cornerRadius: Theme.segRadius).fill(filled ? Theme.pill : Theme.canvas)
            .hairline(radius: Theme.segRadius, color: filled ? .clear : Theme.lineSoft)
            .allowsHitTesting(false)
    }
}

private struct SegmentChoice: View {
    let title: String
    var count: Int?
    let active: Bool
    let compact: Bool
    var width: CGFloat?
    let height: CGFloat
    let choose: () -> Void
    @State private var hover = false
    var body: some View {
        let size: CGFloat = compact ? 11.5 : 12.5
        Button(action: choose) {
            HStack(spacing: 4) {
                Text(title).font(.ui(size, .semibold)).hidden().overlay {
                    Text(title).ui(size, active ? .semibold : .regular,
                                   active ? Theme.ink : hover ? Theme.ink2 : Theme.control).fixedSize()
                }
                if let count { Text("\(count)").ui(size - 1, .medium, Theme.control) }
            }.padding(.horizontal, compact ? 6 : 11).frame(width: width, height: height).contentShape(Rectangle())
        }.buttonStyle(.plain).focusEffectDisabled().onHover { hover = $0 }
            .controlLabel(title).accessibilityAddTraits(active ? [.isSelected] : [])
    }
}
