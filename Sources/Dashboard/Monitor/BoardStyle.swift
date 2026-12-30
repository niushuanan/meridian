import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

enum BoardPalette {
    static let canvas = Color(nsColor: NSColor(rgb: 0xFAFAFC))
    static let sage = Color(nsColor: NSColor(rgb: 0x34694F))
    static let sageWash = Color(nsColor: NSColor(rgb: 0xE1F3E8))

    static func tint(_ kind: BoardPinKind) -> Color {
        switch kind {
        case .error: Color(nsColor: NSColor(rgb: 0xFF807B))
        case .perf: Color(nsColor: NSColor(rgb: 0xFFCB50))
        case .ux: Color(nsColor: NSColor(rgb: 0x8294FA))
        }
    }
}

extension View {
    func boardSurface(_ kind: BoardPinKind, spread: CGFloat = 148, radius: CGFloat = Theme.cardRadius,
                      edge: Color = Theme.line) -> some View {
        let shade = BoardPalette.tint(kind)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let wash = RadialGradient(stops: [
            .init(color: shade.opacity(0.48), location: 0),
            .init(color: shade.opacity(0.23), location: 0.38),
            .init(color: shade.opacity(0.05), location: 0.73),
            .init(color: shade.opacity(0), location: 1)
        ], center: .topTrailing, startRadius: 0, endRadius: spread)
        return background(wash, in: shape).background(Theme.canvas, in: shape)
            .hairline(radius: radius, color: edge).contentShape(shape)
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
    var limit = 3
    var showDelivery = false
    @Environment(Workspace.self) private var workspace

    var body: some View {
        let labels = entry.labels(limit: limit)
        BoardWrap(spacing: limit == 2 ? 6 : 8) {
            ForEach(labels, id: \.self) { label in
                Text(label).ui(limit == 2 ? 11.5 : 12, .regular, Theme.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Theme.pill, in: Capsule()).allowsHitTesting(false)
            }
            if showDelivery, let label = entry.deliveryLabel {
                Button {
                    workspace.navigate(.pipeline, id: "work:" + entry.pin.linkedTaskID)
                } label: {
                    HStack(spacing: 4) {
                        Text(label)
                        Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold))
                    }.ui(12, .medium, BoardPalette.sage).fixedSize()
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(BoardPalette.sageWash, in: Capsule())
                }
                .focusEffectDisabled().controlID("board-flow-" + entry.id).help("查看交付任务")
            }
        }
    }
}
