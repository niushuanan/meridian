import Foundation
import Instrument
import WorkbenchCore

extension TourShowcase {
    // Compose normal task histories in memory. No factory store or desktop clients are opened.
    static func tasks(_ config: WorkbenchConfig) throws -> FactorySnapshot {
        var histories = [[WorkEvent]]()
        var serial: Int64 = 0
        typealias Step = (Int, WorkClient, Int, String)
        func task(_ id: String, _ project: String, _ title: String, _ steps: [Step], ask: String? = nil) throws {
            var history = [WorkEvent]()
            for (minutes, client, number, note) in steps {
                let stage = config.workflow.stages[number - 1]
                var update = WorkUpdate()
                update.id = id
                update.title = title
                update.project = project
                update.client = client
                update.conversation = id + "-" + client.rawValue
                update.note = note
                update.step = stage.name
                update.stage = stage.stage
                update.state = stage.role == .approval ? .needsYou : stage.role == .terminal ? .done : .working
                if stage.role == .approval { update.ask = ask }
                var event = try update.event(after: history, at: now.addingTimeInterval(-60 * Double(minutes)),
                                             names: .init(rules: config.projects), workflow: config.workflow)
                serial += 1
                event.id = serial
                history.append(event)
            }
            histories.append(history)
        }
        try task("canvas", "Meridian", "监控看板增加画布总览", [
            (62, .antigravity, 1, "按风险和环境梳理了六条发现。"),
            (25, .codex, 2, "画布已支持状态筛选，窄窗自动切成两列。"),
            (4, .antigravity, 3, "已核对宽窗和窄窗，截图在上方。")
        ], ask: "请确认画布里的信息是否足够，再决定是否交付。")
        try task("work-1", "Limix", "缩短每日点评生成时间", [
            (85, .antigravity, 1, "找到了耗时最长的汇总查询。"),
            (21, .codex, 2, "正在合并相同的查询。")
        ])
        try task("weekly", "门店运营", "核对门店周报和订单明细", [(13, .codex, 1, "整理各门店的统计口径。")])
        try task("export", "Limix", "报表导出保留门店编号", [
            (115, .codex, 2, "按文本格式导出。"), (68, .antigravity, 4, "已复核，编号前面的零全部保留。")
        ])
        try task("work-0", "Meridian", "精简每日简报", [(2, .antigravity, 1, "整理高危发现和关键指标。")])
        try task("polling", "Limix", "对话退到后台后暂停轮询", [(1, .codex, 2, "正在接入已有事件流。")])
        return FactorySnapshot(histories, rules: config.projects)
    }
}
