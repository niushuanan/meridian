import SwiftUI

struct FloatingToast<Accessory: View>: View {
    let text: String
    let tone: Color
    let dismiss: (() -> Void)?
    let accessory: Accessory

    init(text: String, tone: Color = Theme.ink2, dismiss: (() -> Void)? = nil, @ViewBuilder accessory: () -> Accessory) {
        self.text = text
        self.tone = tone
        self.dismiss = dismiss
        self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(text).ui(12, .medium, tone).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            accessory
            if let dismiss {
                ActionButton("", icon: "xmark", action: dismiss).controlLabel("关闭提示")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, dismiss == nil ? 12 : 8)
        .padding(.vertical, 7)
        .frame(minHeight: 34)
        .floatingPanel(radius: 11, opacity: 0.98)
    }
}

extension FloatingToast where Accessory == EmptyView {
    init(text: String, tone: Color = Theme.ink2, dismiss: (() -> Void)? = nil) {
        self.init(text: text, tone: tone, dismiss: dismiss) { EmptyView() }
    }
}
