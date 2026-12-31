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
        case .agent: "智能路由 · 意图直达"
        case .token: "全栈算力遥测 · 掌控 AI 算力账本"
        case .efficiency: "提交节奏、交付耗时和 CI 通过率，一屏复盘"
        case .board: "主动巡检 · 捕获异常，拍板即派修"
        case .pipeline: "多 AI 异步交付 · 产能与质量"
        case .settings: "可编程工程底座 · 编排你的 AI 研发军团"
        }
    }

    var detail: String {
        switch self {
        case .agent:
            "自动解析上下文、智能分配任务并路由给最合适的 Harness 与对话窗口，\n把精力留给架构与思考。"
        case .token:
            "「效能工程总览」的「Token 统计」汇总多款 AI 工具的用量与费用。\n对比 Codex、Antigravity 和 Claude Code 的缓存节省与今日预测。"
        case .efficiency:
            "在「效能工程总览」切到「开发效能」，查看本机提交节奏和平均任务耗时。\n按项目查看 CI 一次通过率，找出经常失败的门禁。"
        case .board:
            "自动扫描各环境的高危异常与性能瓶颈，生成带证据与根因的每日简报。\n你只需审阅风险并拍板，修复任务直接智能路由给 AI 处理。"
        case .pipeline:
            "智能分配任务到开发、独立复审与实测各环节，多个 AI 并发推进、交叉把关，\n让代码质量大幅跃升。你无需盯过程，只在关键节点做最终判断与决策。"
        case .settings:
            "自由组合 AI 引擎、协作 Agent 和交付阶段，或复制提示词让 AI 帮你配置。\n在「工作区与预设」里展开代码工作区，选择 CI 适配器并测试连接。"
        }
    }
}
