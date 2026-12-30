import SwiftUI
import Instrument
import WorkbenchCore

enum BoardPalette {
    static let canvas = Color(nsColor: NSColor(rgb: 0xFAFAFC))
    static let sage = Color(nsColor: NSColor(rgb: 0x34694F))
    static let sageWash = Color(nsColor: NSColor(rgb: 0xE1F3E8))

    static let caution = Color(nsColor: NSColor(rgb: 0xFFCB50))
    static let glow = Color(nsColor: NSColor(rgb: 0x8294FA))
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

struct BoardLabels: View {
    let entry: BoardPinEntry

    var body: some View {
        BoardWrap(spacing: 8) {
            ForEach(entry.labels(limit: 4), id: \.self) { label in
                Text(label).ui(12, .medium, Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Theme.pill, in: Capsule())
            }
        }
    }
}
