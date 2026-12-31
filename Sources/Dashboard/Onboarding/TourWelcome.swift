import SwiftUI

struct TourWelcome: View {
    let tour: TourState
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    var body: some View {
        VStack(spacing: 0) {
            TourWelcomeArt(reducedMotion: reducedMotion)
            Text("智能分配任务给多个 AI 并行研发与交叉复审，\n大幅拉升代码质量——你只做最终判断与决策。")
                .ui(14.5, .regular, Theme.ink2).lineSpacing(5).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .scrollTargetFrame("tour-value").padding(.top, 8)
            ActionButton("开始导览", kind: .primary, height: 36, radius: 9, action: tour.next)
                .controlID("tour-start").padding(.top, 20)
            ActionButton("跳过", height: 30) { tour.dismiss() }.controlID("tour-skip").padding(.top, 4)
        }
        .padding(16).frame(width: 574).floatingPanel(radius: 18)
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
