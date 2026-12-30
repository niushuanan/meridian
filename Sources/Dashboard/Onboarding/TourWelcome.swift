import SwiftUI

struct TourWelcome: View {
    let tour: TourState
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    var body: some View {
        VStack(spacing: 0) {
            TourWelcomeArt(reducedMotion: reducedMotion)
                .frame(height: 236)
                .background(LinearGradient(colors: [Theme.merged.opacity(0.07), Theme.canvas],
                                           startPoint: .top, endPoint: .bottom))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .scrollTargetFrame("tour-art")
            Text("让不同的 AI 一起完成一件事").ui(26, .semibold).padding(.top, 20)
            Text("用示范数据走一遍派发、跟进和验收，不会改动本机数据。")
                .ui(14, .regular, Theme.ink2).padding(.top, 10)
            if !tour.failure.isEmpty { Text(tour.failure).ui(13, .medium, Theme.failed) }
            ActionButton("开始导览", kind: .primary, height: 36, radius: 9, action: tour.next)
                .controlID("tour-start").padding(.top, 26)
            ActionButton("跳过", height: 30) { tour.dismiss() }.controlID("tour-skip").padding(.top, 6)
        }
        .padding(16).frame(width: 574).floatingPanel(radius: 20)
        .overlay(alignment: .topTrailing) { TourClose(tour: tour).padding(22) }
        .controlID("tour-welcome")
    }
}

struct TourClose: View {
    let tour: TourState

    var body: some View {
        ActionButton("", icon: "xmark") { tour.dismiss() }
            .accessibilityLabel("关闭导览").help("关闭导览 Esc").controlID("tour-close")
    }
}
