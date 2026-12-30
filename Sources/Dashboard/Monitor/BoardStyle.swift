import SwiftUI
import Instrument
import WorkbenchCore

enum BoardPalette {
    static let canvas = Color(nsColor: NSColor(rgb: 0xFAFAFC))
    static let sage = Color(nsColor: NSColor(rgb: 0x34694F))
}

extension BoardSeverity {
    var tone: Color {
        switch self {
        case .p0: Theme.destructive
        case .p1: Theme.waiting
        case .p2: Theme.merged
        }
    }
}

// Keep short lists snug and give the header and actions first claim on the available height.
struct BoardFindingList<Rows: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let rows: Rows
    @State private var contentHeight: CGFloat?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) { rows }
        }
        .scrollBounceBehavior(.basedOnSize)
        .onScrollGeometryChange(for: CGFloat.self) { min($0.contentSize.height, maxHeight) }
            action: { _, height in contentHeight = height }
        .frame(maxHeight: contentHeight ?? maxHeight)
        .layoutPriority(-1)
    }
}

// Measure the chips themselves, including any delivery action or multi-select toggle.
struct BoardWrap: Layout {
    var spacing: CGFloat = 7

    private func layout(_ width: CGFloat, _ subviews: Subviews, origin: CGPoint? = nil) -> CGSize {
        var x: CGFloat = 0, y: CGFloat = 0, height: CGFloat = 0, used: CGFloat = 0
        for item in subviews {
            let ideal = item.sizeThatFits(.unspecified)
            let size = ideal.width > width ? item.sizeThatFits(.init(width: width, height: nil)) : ideal
            if x > 0, x + size.width > width {
                x = 0
                y += height + spacing
                height = 0
            }
            if let origin {
                item.place(at: CGPoint(x: origin.x + x, y: origin.y + y), proposal: .init(size))
            }
            used = max(used, x + size.width)
            x += size.width + spacing
            height = max(height, size.height)
        }
        return CGSize(width: used, height: y + height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        layout(proposal.width ?? .infinity, subviews)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = layout(bounds.width, subviews, origin: bounds.origin)
    }
}
