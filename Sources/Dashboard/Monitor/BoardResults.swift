import SwiftUI
import Instrument
import WorkbenchCore

struct BoardResults: View {
    let state: BoardState
    let entries: [BoardPinEntry]

    var body: some View {
        if state.mode == .review {
            VStack(alignment: .leading, spacing: 16) {
                Text("已审阅全部 \(entries.count) 项发现").ui(20, .semibold)
                Hairline()
                results
            }
            .padding(24).frame(maxWidth: 820, alignment: .leading)
            .surfaceCard(radius: 16).padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            results
        }
    }

    private var results: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(entries) { entry in
                    HStack(spacing: 16) {
                        Button { state.openPin(entry.id) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(entry.pin.title).ui(14, .medium)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(entry.deliveryLabel ?? entry.status.label)
                                    .ui(12, .regular, BoardPalette.sage)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).focusEffectDisabled().controlID("board-result-" + entry.id)
                        BoardDeliveryLinks(entry: entry, showStatus: false).fixedSize()
                    }
                    .padding(.vertical, 12)
                    if entry.id != entries.last?.id { Hairline() }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 372).fixedSize(horizontal: false, vertical: true)
        .controlID("board-results")
    }
}
