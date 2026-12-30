import SwiftUI
import Instrument
import WorkbenchCore

struct BoardResults: View {
    let state: BoardState
    let entries: [BoardPinEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if state.mode == .review {
                Text("已审阅全部 \(entries.count) 项发现").ui(20, .semibold)
                Hairline()
            }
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
        }
        .frame(maxWidth: 820, alignment: .leading)
        .padding(state.mode == .review ? 24 : 0).controlID("board-results")
        .frame(maxWidth: .infinity, maxHeight: state.mode == .review ? .infinity : nil)
    }
}
