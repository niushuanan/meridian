import SwiftUI

struct TourWelcome: View {
    let tour: TourState
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    var body: some View {
        VStack(spacing: 0) {
            TourWelcomeArt(reducedMotion: reducedMotion)
            Text("不到 2 分钟，沿每个板块完成最小启动配置，马上用起来。")
                .ui(13.5, .regular, Theme.control)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .scrollTargetFrame("tour-value")
                .padding(.top, 8)
            HStack(spacing: 8) {
                badge("超轻量")
                badge("不改现有配置")
                badge("随时可跳过")
            }
            .padding(.top, 14)
            ActionButton("开始了解并启动", trailingIcon: "arrow.right", kind: .primary, height: 36, radius: 9, action: tour.next)
                .controlID("tour-start")
                .padding(.top, 20)
            ActionButton("暂时跳过", height: 28) { tour.dismiss() }
                .controlID("tour-skip")
                .padding(.top, 6)
        }
        .padding(.horizontal, 22).padding(.vertical, 20)
        .frame(width: 556)
        .floatingPanel(radius: 18)
        .overlay(alignment: .topTrailing) { TourClose(tour: tour).padding(16) }
        .controlID("tour-welcome")
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .ui(11.5, .medium, Theme.ink2)
            .padding(.horizontal, 10).frame(height: 24)
            .insetWell(radius: 12, color: Theme.inset)
            .hairline(radius: 12, color: Theme.lineSoft)
    }
}

struct TourClose: View {
    let tour: TourState

    var body: some View {
        ActionButton("", icon: "xmark") { tour.dismiss() }
            .accessibilityLabel("关闭导览").help("关闭导览 Esc").controlID("tour-close")
    }
}
