import SwiftUI

// Observe pointer changes only in the overlay and its readout, outside the chart marks.
@Observable @MainActor final class ChartCursor {
    private var hover: Int?
    private(set) var locked: Int?
    var selection: Int? { locked ?? hover }

    func move(_ index: Int?) {
        if hover != index { hover = index }
    }

    func toggle(_ index: Int?) {
        locked = locked == index ? nil : index
    }
}

struct CursorLayer<Content: View>: View {
    let cursor: ChartCursor
    @ViewBuilder let content: (Int?) -> Content

    var body: some View { content(cursor.selection) }
}

// A single cutout keeps the selected column at its original brightness.
struct ColumnFocus: View {
    let rect: CGRect
    let opacity: Double

    var body: some View {
        Canvas { context, size in
            var mask = Path(CGRect(origin: .zero, size: size))
            mask.addRect(rect)
            context.fill(mask, with: .color(Theme.canvas.opacity(opacity)), style: FillStyle(eoFill: true))
        }.allowsHitTesting(false)
    }
}
