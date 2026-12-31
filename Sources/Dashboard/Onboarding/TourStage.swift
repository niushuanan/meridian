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
        case .efficiency: "提交节奏、交付耗时和 CI 通过率，一屏复盘"
        case .board: "自动巡检发现问题，你来审阅和派修"
        case .pipeline: "多个 AI 接力，进度和验收都在这里"
        case .settings: "按你的习惯配置引擎、Agent 和流程"
        }
    }

    var detail: String {
        switch self {
        case .agent:
            "按右 Shift 或点精灵说出需求，也可以点右侧胶囊打字。核对上方显示的项目和对话，按回车发给 Antigravity 或 Codex。"
        case .token:
            "在「效能工程总览」的「Token 统计」里，对比各个客户端的用量、费用和缓存节省，还能查看今天的用量预测。"
        case .efficiency:
            "切到「开发效能」，查看本机代码提交、任务平均耗时和各仓库 CI 一次通过率。点选项目，还能查到哪道门禁经常失败。"
        case .board:
            "定时巡检后，每日简报会把高危问题排在前面。点开一项，核对指标、证据和建议，再点「开始处理」交给 AI 修复。"
        case .pipeline:
            "从开发、复审到实测，每个 AI 的进展都记在同一张任务卡里。点「等你拍板」查看待确认的任务，核对结果后就能收工。"
        case .settings:
            "在这里选 AI 引擎、添加协作 Agent、调整交付阶段。展开「工作区与预设」里的代码工作区，还能配置 CI 适配器并测试连接。"
        }
    }
}
