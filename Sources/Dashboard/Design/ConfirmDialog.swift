import SwiftUI

struct ConfirmDialog<Target: View, Actions: View>: View {
    let title: String
    var detail = ""
    let dialogID: String
    var width: CGFloat = 396
    var busy = false
    let dismiss: () -> Void
    @ViewBuilder var target: () -> Target
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        ZStack {
            Theme.ink.opacity(0.12).contentShape(Rectangle())
                .onTapGesture { if !busy { dismiss() } }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 14) {
                Text(title).ui(15, .semibold, Theme.ink)
                target()
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .insetWell(radius: 10, color: Theme.inset)
                if !detail.isEmpty {
                    Text(detail).ui(12.5, .regular, Theme.ink2)
                        .lineSpacing(3.5).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    actions()
                }
                .padding(.top, 4)
                .disabled(busy)
            }
            .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 18)
            .frame(width: width)
            .floatingPanel(radius: 16, opacity: 1)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .controlID(dialogID)
        }
    }
}
