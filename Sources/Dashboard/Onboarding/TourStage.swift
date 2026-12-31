import SwiftUI

struct TourStage: View {
    let tour: TourState
    let index: Int

    var body: some View {
        let stations = tour.stations
        let target = stations[index]
        let count = "\(index + 1) / \(stations.count)"
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                NavIcon(page: target.page, selected: true).frame(width: 22, height: 22)
                HStack(spacing: 6) {
                    Text(target.title).ui(17, .semibold).fixedSize(horizontal: false, vertical: true)
                        .scrollTargetFrame("tour-title")
                    if target == .agent { TourBrushMark.ten }
                    if target == .pipeline { TourBrushMark.hundred }
                }
                .frame(height: 32).accessibilityElement(children: .combine)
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
        case .agent: "智能路由 · 意图直达最强 AI"
        case .token: "全栈算力遥测 · 掌控 AI 杠杆回报"
        case .board: "主动巡检与自愈 · 隐患止于上线前"
        case .pipeline: "多 AI 异步交付 · 产能与质量"
        case .settings: "可编程工程底座 · 编排你的 AI 研发军团"
        }
    }

    var detail: String {
        switch self {
        case .agent:
            "告别在终端和对话窗口间反复切换。说出或输入意图，Meridian 自动解析上下文，\n智能分配任务并路由给最合适的 AI 接手——把精力留给架构与思考。"
        case .token:
            "跨 Codex、Antigravity、Claude Code 聚合 Token 消耗、缓存复用率与趋势预测，\n量化多 AI 军团的算力投入与工程产出比。"
        case .board:
            "自动捕获各环境的高危异常与性能瓶颈，生成带证据与根因的每日简报。\n你只需审阅风险并拍板，修复任务直接智能路由给 AI 闭环。"
        case .pipeline:
            "智能分配任务到开发、独立复审与实测各环节，多个 AI 并发推进、交叉把关，\n让代码质量大幅跃升。执行全部托管，只在关键节点由你做最终判断与决策。"
        case .settings:
            "自由组合底层引擎、协作 Agent 与交付流水线，定制高并发工程工作流。\n复制一段提示词，让 AI 自己完成整套配置。"
        }
    }
}
