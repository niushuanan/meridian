import SwiftUI
import Instrument
import WorkbenchCore

struct BoardResults: View {
    let state: BoardState
    let entries: [BoardPinEntry]

    var body: some View {
        let period = state.selectedDay.map {
            $0 == state.snapshot.today ? "今日" : BoardClock.shortLabel($0, today: "")
        } ?? "近 7 天"
        let declined = entries.count { $0.status == .declined }
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                SpriteView(size: 36, poster: 0)
                VStack(alignment: .leading, spacing: 5) {
                    Text(period + "全部拍板完毕").ui(20, .semibold)
                    let summary = "已处理 \(entries.count) 项"
                    Text(declined > 0 ? summary + "，其中 \(declined) 项已记入「已避坑」" : summary)
                        .ui(12.5, .regular, Theme.control)
                }
            }
            Hairline()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(entries) { entry in
                        HStack(spacing: 16) {
                            Button { state.openPin(entry.id) } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(entry.pin.title).ui(14, .medium)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text(entry.deliveryLabel ?? entry.status.label)
                                        .ui(12, .regular, entry.status == .declined ? Theme.control : BoardPalette.sage)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).focusEffectDisabled().controlID("board-result-" + entry.id)
                            if entry.status != .declined {
                                BoardDeliveryLinks(entry: entry, showStatus: false).fixedSize()
                            }
                        }
                        .padding(.vertical, 12)
                        if entry.id != entries.last?.id { Hairline() }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 372).fixedSize(horizontal: false, vertical: true)
        }
        .padding(26).frame(maxWidth: 780, alignment: .leading)
        .surfaceCard(radius: 16).controlID("board-results")
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
