import SwiftUI
import WorkbenchCore

struct FinishConfirmation: View {
    let state: DeliveryState
    let item: WorkItem

    private var stageText: String {
        let stage = item.latest.stage
        return stage == .other ? stage.label : "\(stage.number) \(stage.label)"
    }

    var body: some View {
        ConfirmDialog(
            title: "标记这项任务收工？",
            detail: "追加收工记录并移出进行中队列，不会中止客户端里的对话。",
            dialogID: "finish-confirm-dialog",
            busy: state.finishing,
            dismiss: state.cancelFinish
        ) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).ui(13, .medium, Theme.ink).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(item.project) · \(stageText) · \(item.state.label)")
                    .ui(12, .regular, Theme.control).lineLimit(1)
            }.padding(.top, 8)
        } actions: {
            Spacer()
            ActionButton("取消", kind: .outline, height: 30, radius: 7, action: state.cancelFinish)
                .controlID("cancel-finish")
            ActionButton("确认收工", kind: .primary, tint: Theme.done, height: 30, radius: 7, action: state.confirmFinish)
                .controlID("confirm-finish")
        }
    }
}
