import SwiftUI
import WorkbenchCore

struct FinishConfirmation: View {
    let state: DeliveryState
    let item: WorkItem

    var body: some View {
        ConfirmDialog(
            title: "标记这项任务收工？",
            detail: "会给该任务追加一条收工记录并移出进行中队列，不会中止客户端里的对话。",
            dialogID: "finish-confirm-dialog",
            busy: state.finishing,
            dismiss: state.cancelFinish
        ) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(item.project).ui(12, .medium, Theme.control).lineLimit(1).help(item.project)
                    Spacer(minLength: 0)
                    StageCaption(stage: item.latest.stage)
                    Hairline(axis: .vertical, color: Theme.line).frame(height: 12)
                    Text(item.state.label).ui(11.5, .medium, Theme.control).fixedSize()
                }
                WorkListTitle(item: item)
            }
        } actions: {
            Spacer()
            ActionButton("取消", kind: .outline, height: 32, radius: 8, action: state.cancelFinish)
                .controlID("cancel-finish")
            ActionButton("确认收工", kind: .primary, tint: Theme.done, height: 32, radius: 8, action: state.confirmFinish)
                .controlID("confirm-finish")
        }
    }
}
