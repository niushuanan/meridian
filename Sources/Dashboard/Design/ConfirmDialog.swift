import SwiftUI

struct ConfirmDialog<Body: View, Actions: View>: View {
    let title: String
    let detail: String
    let dialogID: String
    let width: CGFloat
    let busy: Bool
    let dismiss: () -> Void
    let content: Body
    let actions: Actions

    init(title: String, detail: String = "", dialogID: String, width: CGFloat = 368,
         busy: Bool = false, dismiss: @escaping () -> Void,
         @ViewBuilder content: () -> Body, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.detail = detail
        self.dialogID = dialogID
        self.width = width
        self.busy = busy
        self.dismiss = dismiss
        self.content = content()
        self.actions = actions()
    }

    var body: some View {
        ZStack {
            Theme.ink.opacity(0.12).contentShape(Rectangle())
                .onTapGesture { if !busy { dismiss() } }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).ui(15, .semibold, Theme.ink)
                content
                if !detail.isEmpty {
                    Text(detail).ui(12.5, .regular, Theme.ink2)
                        .lineSpacing(3.5).fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                }
                HStack(spacing: 8) {
                    actions
                }
                .padding(.top, 18)
                .disabled(busy)
            }
            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 18)
            .frame(width: width)
            .floatingPanel(radius: 14, opacity: 1)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .controlID(dialogID)
        }
    }
}

extension ConfirmDialog where Body == EmptyView {
    init(title: String, detail: String = "", dialogID: String, width: CGFloat = 368,
         busy: Bool = false, dismiss: @escaping () -> Void, @ViewBuilder actions: () -> Actions) {
        self.init(title: title, detail: detail, dialogID: dialogID, width: width, busy: busy, dismiss: dismiss) {
            EmptyView()
        } actions: {
            actions()
        }
    }
}
