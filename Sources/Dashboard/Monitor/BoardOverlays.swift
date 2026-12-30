import SwiftUI
import Instrument
import WorkbenchCore

struct BoardMemories: View {
    let state: BoardState

    var body: some View {
        let memories = state.snapshot.entries.filter { $0.status == .declined }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("已避坑").ui(14.5, .semibold)
                Spacer()
                ActionButton("", icon: "xmark") { state.tool = nil }.controlLabel("关闭已避坑")
            }
            if memories.isEmpty {
                Text("这里会保留你暂不同意的方案。").ui(12.5, .regular, Theme.control)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(memories) { entry in
                            Hairline()
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(entry.pin.title).ui(13, .medium)
                                    if !entry.pin.declinedReason.isEmpty {
                                        Text(entry.pin.declinedReason).ui(12, .regular, Theme.control)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                ActionButton("恢复", kind: .outline, height: 26) { state.restore(entry.pin) }
                                    .controlID("board-restore-" + entry.id)
                            }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 310).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16).frame(width: 340).surfaceCard().controlID("board-memory-card")
    }
}
