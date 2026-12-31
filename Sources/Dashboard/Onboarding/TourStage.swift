import SwiftUI

struct TourStage: View {
    let tour: TourState
    let index: Int

    var body: some View {
        let stations = tour.stations
        let target = stations[index]
        let count = "\(index + 1) / \(stations.count)"
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                NavIcon(page: target.page, selected: true).frame(width: 22, height: 22)
                Text(target.title).ui(17, .semibold).fixedSize(horizontal: false, vertical: true)
                    .scrollTargetFrame("tour-title")
                Spacer(minLength: 0)
                Text(count).ui(12.5, .medium, Theme.control).monospacedDigit().scrollTargetFrame(count)
                TourClose(tour: tour)
            }
            Text(target.detail).ui(13.5, .regular, Theme.ink2).lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true).scrollTargetFrame("tour-body")
            HStack(spacing: 10) {
                ActionButton("跳过", height: 32) { tour.dismiss() }.controlID("tour-skip")
                Spacer()
                ActionButton("上一步", kind: .outline, height: 32, action: tour.back)
                    .help("上一步  ←").controlID("tour-back")
                ActionButton(index + 1 == stations.count ? "完成导览" : "下一步",
                             kind: .primary, height: 32, action: tour.next)
                    .help("继续  → 或回车").controlID("tour-next")
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 18)
        .floatingPanel(radius: 18)
    }
}

private extension TourTarget {
    var title: String {
        switch self {
        case .agent: "开口说或打字，把任务交给合适的 AI"
        case .token: "各个 AI 工具的用量和花费，一本账看清"
        case .board: "自动巡检发现问题，你来审阅和派修"
        case .pipeline: "多个 AI 接力，进度和验收都在这里"
        case .settings: "按你的习惯配置引擎、Agent 和流程"
        }
    }

    var detail: String {
        switch self {
        case .agent:
            "按右 Shift 或点精灵说出需求，也可以点右侧卡片打字。Meridian 会匹配项目和已有对话，你确认后就能把任务交给 Antigravity 或 Codex。"
        case .token:
            "对比 Codex、Antigravity 和 Claude Code 的 Token 用量，看看缓存省了多少钱。切换时间范围或按客户端查看，还能估算今天会用多少。"
        case .board:
            "定时巡检后，每日简报会把高危问题排在前面。点开一项，核对指标、证据和建议，再点「开始处理」交给 AI 修复。"
        case .pipeline:
            "从开发、复审到实测，每个 AI 的进展都记在同一张任务卡里。点「等你拍板」查看待确认的任务，核对结果后就能收工。"
        case .settings:
            "在这里选 AI 引擎、添加协作 Agent，也能调整交付阶段和工作区。想让 AI 帮忙配置，复制提示词发给它就行。"
        }
    }
}
