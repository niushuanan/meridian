import SwiftUI
import MenuPanel

extension Binding where Value: CaseIterable & Equatable & Sendable {
    var choiceIndex: Binding<Int> {
        let values = Array(Value.allCases)
        return Binding<Int>(get: { values.firstIndex(of: wrappedValue) ?? 0 },
                            set: { wrappedValue = values[$0] })
    }
}

struct InsetSeg<Separator: View>: View {
    let items: [String]
    @Binding var selected: Int
    let counts: [Int?]
    let brands: [BrandLogos?]
    let compact: Bool
    let itemWidth: CGFloat?
    let separator: (Int) -> Separator
    @Namespace private var slider
    @Environment(\.accessibilityReduceMotion) private var reduced

    init(items: [String], selected: Binding<Int>, counts: [Int?] = [], brands: [BrandLogos?] = [],
         compact: Bool = false, itemWidth: CGFloat? = nil,
         @ViewBuilder separator: @escaping (Int) -> Separator = { _ in EmptyView() }) {
        self.items = items
        _selected = selected
        self.counts = counts
        self.brands = brands
        self.compact = compact
        self.itemWidth = itemWidth
        self.separator = separator
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                if i > 0 { separator(i) }
                SegmentChoice(title: items[i], count: counts.indices.contains(i) ? counts[i] : nil,
                              brand: brands.indices.contains(i) ? brands[i] : nil,
                              active: i == selected, compact: compact, width: itemWidth) { selected = i }
                    .background {
                        if selected == i { SegmentThumb().matchedGeometryEffect(id: "thumb", in: slider) }
                    }
            }
        }.padding(2).insetWell(radius: 8, color: Theme.pill).fixedSize()
            .animation(reduced ? nil : .spring(duration: 0.27, bounce: 0.12), value: selected)
    }
}

private struct SegmentThumb: View {
    var body: some View {
        RoundedRectangle(cornerRadius: Theme.segRadius).fill(Theme.canvas)
            .hairline(radius: Theme.segRadius, color: Theme.lineSoft)
            .allowsHitTesting(false)
    }
}

private struct SegmentChoice: View {
    let title: String
    var count: Int?
    let brand: BrandLogos?
    let active: Bool
    let compact: Bool
    var width: CGFloat?
    let choose: () -> Void
    @State private var hover = false
    var body: some View {
        let size: CGFloat = compact ? 11.5 : 12.5
        Button(action: choose) {
            HStack(spacing: 4) {
                if let brand {
                    BrandSymbol(brand: brand).frame(width: 14, height: 14).accessibilityHidden(true)
                }
                Text(title).font(.ui(size, .semibold)).hidden().overlay {
                    Text(title).ui(size, active ? .semibold : .regular,
                                   active ? Theme.ink : hover ? Theme.ink2 : Theme.control).fixedSize()
                }
                if let count { Text("\(count)").ui(size - 1, .medium, Theme.control) }
            }.padding(.horizontal, compact ? 6 : 11).frame(width: width, height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).focusEffectDisabled().onHover { hover = $0 }
            .tourCue(TourCue(rawValue: title)).controlLabel(title).accessibilityAddTraits(active ? [.isSelected] : [])
    }
}
