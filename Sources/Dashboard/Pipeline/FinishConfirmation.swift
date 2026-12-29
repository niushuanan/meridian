import SwiftUI
import WorkbenchCore

struct FinishConfirmation: View {
    let state: DeliveryState
    let item: WorkItem

    var body: some View {
        ZStack {
            Theme.ink.opacity(0.12).contentShape(Rectangle())
                .onTapGesture(perform: state.cancelFinish).accessibilityHidden(true)
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark").ui(13, .medium, Theme.done)
                            .frame(width: 28, height: 28).insetWell(radius: 8, color: Theme.done.opacity(0.10))
                        Text("标记这项任务收工？").ui(14, .semibold)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(item.project).ui(12, .medium, Theme.control).lineLimit(1).help(item.project)
                            Spacer(minLength: 0)
                            StageCaption(stage: item.latest.stage)
                            Hairline(axis: .vertical, color: Theme.line).frame(height: 12)
                            Text(item.state.label).ui(11.5, .medium, Theme.control).fixedSize()
                        }
                        WorkListTitle(item: item)
                    }.padding(.horizontal, 12).padding(.vertical, 10)
                        .insetWell(radius: 8).hairline(radius: 8, color: Theme.lineSoft)
                    Text("会给该任务追加一条收工记录并移出进行中队列，不会中止客户端里的对话。")
                        .ui(12.5, .regular, Theme.ink2).tracking(-0.35).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }.padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 18)
                Hairline(color: Theme.lineSoft)
                HStack(spacing: 8) {
                    Spacer()
                    ActionButton("取消", kind: .outline, height: 28, action: state.cancelFinish)
                        .controlID("cancel-finish")
                    ActionButton("确认收工", kind: .primary, tint: Theme.done, height: 28, action: state.confirmFinish)
                        .controlID("confirm-finish")
                }.padding(.horizontal, 18).padding(.vertical, 12).background(Theme.inset)
                    .disabled(state.finishing)
            }.frame(width: 396).floatingPanel(radius: 14, opacity: 1)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .controlID("finish-confirm-dialog")
        }
    }
}
