import AppKit
import WorkbenchCore
import Instrument

extension Scenes {
    private struct PreviewExecutor: ConversationExecutor {
        func open(_ url: URL) -> Bool { url.scheme == "codex" || url.scheme == "x-apple.systempreferences" }
        func openApplicationURL(_ url: URL, bundleID: String) async throws {
            guard open(url) else { throw Problem("样本不会打开客户端") }
        }
        func openTerminal(_ command: URL) async throws { throw Problem("样本不会打开终端") }
        func activate(bundleID: String) async throws -> pid_t { 0 }
        var accessibilityTrusted: Bool { false }
        func select(_ source: WorkSource, pid: pid_t) async throws { throw Problem("样本不会操作客户端") }
        func copy(_ text: String) {}
        func reveal(_ folder: URL) {}
    }

    static var inertConversations: ConversationActions {
        let temp = FileManager.default.temporaryDirectory
        return ConversationActions(profile: temp.appending(path: "preview"), temporary: temp, executor: PreviewExecutor())
    }

    static func expandedConfig(_ count: Int) -> WorkbenchConfig {
        var config = legacyConfig
        var workflow = WorkflowConfig()
        let extra = (0..<max(0, count - workflow.stages.count)).map { i in
            StageDefinition(id: "step-\(i)", name: "处理步骤 \(i + 1)", progress: 55 + 29 * i / count)
        }
        workflow.stages.insert(contentsOf: extra, at: 2)
        config.workflow = workflow
        return config
    }

    static func dynamicFactory(_ config: WorkbenchConfig) -> FactorySnapshot {
        let workflow = config.workflow
        let clients = config.agents.filter(\.enabled).map(\.client)
        var histories = [[WorkEvent]]()
        for (index, stage) in workflow.all.enumerated() {
            var update = WorkUpdate()
            update.id = "demo-" + stage.id
            update.title = "核对交付结果 \(index + 1)"
            update.project = "Meridian"
            update.client = clients.isEmpty ? WorkClient(rawValue: "sample") : clients[index % clients.count]
            update.conversation = String(format: "019c6912-1d2b-7220-8888-%012d", index + 1)
            update.stage = stage.stage
            update.state = stage.role == .terminal ? .done : stage.role == .approval ? .needsYou : .working
            update.note = stage.name + " · 已记录本次进展。"
            var event = try! update.event(after: [], at: now.addingTimeInterval(-Double(index + 1) * 60),
                                          names: .init(rules: config.projects), workflow: workflow)
            event.id = Int64(index + 1)
            histories.append([event])
        }
        return FactorySnapshot(histories, rules: config.projects)
    }

    static func completedShift() throws -> FactorySnapshot {
        let start = Calendar.current.startOfDay(for: now)
        let stages = legacyConfig.workflow.all.filter { $0.role != .terminal }.map(\.stage)
        let histories = try factory().tasks.enumerated().map { index, item in
            var update = WorkUpdate()
            update.id = "shift-\(index)"
            update.title = item.title
            update.project = item.project
            update.client = item.latest.client
            update.conversation = item.latest.source.conversation
            update.conversationTitle = item.title
            update.stage = stages[index % stages.count]
            let date = start.addingTimeInterval(Double(60 * (1 + index * 227 / 14)))
            let first = item.events[0]
            update.note = first.note
            var opened = try update.event(after: [], at: date.addingTimeInterval(first.date.timeIntervalSince(item.latest.date)),
                                          names: .init(rules: legacyConfig.projects), workflow: .v8)
            opened.id = Int64(index * 2 + 1)
            update.state = .done
            update.note = item.deliverable.isEmpty ? "已核对，结果收在交付记录里。" : item.deliverable
            var closed = try update.event(after: [opened], at: date, names: .init(rules: legacyConfig.projects), workflow: .v8)
            closed.id = opened.id + 1
            return [opened, closed]
        }
        return FactorySnapshot(histories, rules: legacyConfig.projects)
    }

    #if !RELEASE_BUNDLE
    // Record the real controls before adding any attachments to the sample tasks.
    static func demoMedia(_ state: DeliveryState, window: NSWindow, folder: URL) async throws -> [WorkMedia] {
        let gif = folder.appending(path: "验收过程.gif")
        let names = ["注意力队列", "交付总览", "任务详情"]
        let pictures = names.map { folder.appending(path: $0 + ".png") }
        let recording = try MediaRecording(gif, window: window, count: 6)
        try await Capture.settle(window)
        try recording.frame(1.2, png: pictures[0])
        try await Capture.click(window, "交付总览")
        try await Capture.click(window, "focus-working")
        try recording.frame(1.3, png: pictures[1])
        try await Capture.click(window, "stage-work-1")
        try await Capture.settle(window)
        try recording.frame(1.8, png: pictures[2])
        try await Capture.click(window, "关闭任务详情")
        try await Capture.settle(window)
        try recording.frame(0.9)
        try await Capture.click(window, "项目车间")
        try recording.frame(1.5)
        try await Capture.click(window, "按状态")
        try recording.frame(1.3)
        try recording.finish()
        state.layout = 0
        state.tab = .timeline
        return [WorkMedia(path: gif.path, caption: "从时间线切到看板，展开任务详情")] +
            pictures.map { WorkMedia(path: $0.path) }
    }
    #endif

    static func factory(withHolds: Bool = false, media: [WorkMedia] = []) -> FactorySnapshot {
        func label(_ stage: WorkStage) -> String { WorkflowConfig.v8.definition(stage)!.name }
        var histories = [[WorkEvent]]()
        var history = [WorkEvent]()
        var update = WorkUpdate()
        var serial: Int64 = 0
        func begin(_ project: String, _ title: String) {
            if !history.isEmpty { histories.append(history) }
            history = []
            update = WorkUpdate()
            update.id = "work-\(histories.count)"
            update.project = project
            update.title = title
        }
        func ping(_ minutes: Int, _ client: WorkClient, _ step: String, _ progress: Int, _ note: String,
                  _ state: WorkState = .working, ask: String? = nil, outcome: StepOutcome? = nil,
                  result: String? = nil, rework: Bool = false, stage: WorkStage? = nil) {
            let serialID = String(format: "%012d", histories.count + 1)
            update.client = client
            update.conversation = (client == .codex ? "019c6912-1d2b-7220-8888-" : "5b52fa57-5432-4123-8999-") + serialID
            update.conversationTitle = update.title
            update.stage = stage
            update.step = step
            update.progress = progress
            update.state = state
            update.note = note
            update.ask = ask
            update.outcome = outcome
            update.deliverable = result
            update.rework = rework
            var event = try! update.event(after: history, at: now.addingTimeInterval(-Double(minutes * 60)),
                                          names: .init(rules: legacyConfig.projects), workflow: .v8)
            serial += 1
            event.id = serial
            history.append(event)
        }

        begin(media.isEmpty ? "Limix" : "Meridian", media.isEmpty ? "飞书机器人企业归属校验与跨租户拦截" : "交付看板与任务详情切换")
        update.branch = media.isEmpty ? "feature/feishu-tenant" : "feature/delivery"
        update.mr = "!532"
        ping(82, .antigravity, "定方案", 5, "梳理授权和任务详情的操作顺序。", stage: .code)
        ping(70, .codex, label(.code), 25, "入口接好了，接着试试重连。")
        ping(42, .codex, "复审", 55, "再走一遍首次授权和重连。", stage: .check)
        ping(36, .codex, "复审", 55, "详情里缺了来源，用户还得自己猜。", outcome: .rejected)
        ping(36, .codex, "二轮修复", 60, "这就把来源补上。", stage: .code)
        ping(12, .codex, "二轮修复", 75, "已补上来源，48 项测试全绿。", outcome: .done)
        update.media = media
        ping(2, .antigravity, "等你拍板", 80, "录屏和关键截图都备好了，等你看一眼～", .needsYou,
             ask: media.isEmpty ? "飞书跨租户拦截的录屏已就位。你看可以走 CI 合入主干了吗？" : "切换看板、展开详情都录好了。你看可以合入主干了吗？")

        begin("Meridian", "Meridian V8 时间线与交付总览")
        ping(70, .antigravity, "梳理设计", 10, "先把最需要你拍板的事放到眼前。", stage: .code)
        update.media = Array(media.prefix(2))
        ping(4, .codex, "打磨动效", 65, "接力轨已经串起来啦，正在调进度条，让它走得更顺。")

        begin("Limix", "应用广场卡片新版视觉打磨")
        ping(75, .antigravity, "调间距", 20, "把长标题和两行简介放一起试试。", stage: .code)
        ping(9, .antigravity, "调间距", 50, "长标题能完整读到了，正在试小窗口。")

        begin("茶店", "门店经营周报自动核对")
        ping(95, .codex, "核对数据", 25, "先对齐经营周报和门店明细。", stage: .check)
        ping(17, .codex, "核对数据", 88, "还差最后两家门店，马上对完啦。")

        begin("体验研究", "整理一线店长访谈")
        ping(100, .codex, "整理访谈", 15, "把大家每天最费时间的事列出来。")
        update.media = media
        ping(21, .antigravity, "整理访谈", 100, "三位店长都提到了交班，原话也放进去啦。", .done,
             result: "访谈纪要整理好了，附 3 条交班流程建议。")

        begin("Limix", "报表导出保留门店编号")
        update.mr = "!519"
        ping(140, .codex, "修复导出", 30, "补上门店编号前面的零。", stage: .code)
        ping(114, .codex, label(.check), 40, "给 001 号门店补了一条测试。")
        ping(103, .codex, label(.deploy), 50, "两台测试机都更新好了。")
        ping(97, .codex, label(.verify), 65, "正在比对表格和页面上的编号。")
        ping(85, .codex, label(.ok), 75, "编号都能对上了。", .needsYou, ask: "可以合入主干了吗？")
        ping(65, .codex, label(.tokyo), 85, "收到，开始跑五项检查。")
        ping(58, .codex, label(.ci), 95, "预检通过，等合入结果。")
        ping(48, .codex, label(.ci), 100, "重新导出试过了，编号一个零也没少。", .done, result: "门店编号按原样导出。")

        for (i, title) in ["把日报发送时间改到早上九点", "补齐巡店清单", "精简账号切换提示",
                           "复核周报渠道口径", "整理新品访谈提纲", "修复月末日期选择", "调整菜单栏行高",
                           "导出月报", "更新安装说明"].enumerated() {
            let m = (i + 1) * 1440
            begin(["Limix", "体验研究", "Meridian"][i % 3], title)
            ping(m + 65 + 7 * i, .codex, "准备", 0, "开工啦。")
            ping(m, .codex, "交付", 100, "已经核对过，可以直接用啦。", .done, result: title, rework: i == 0)
        }
        if withHolds {
            begin("门店培训", "给新同事做一张交班速查表")
            ping(104, .dsh, "整理要点", 25, "交班流程整理好了，准备对照一遍晚班记录。")
            ping(70, .claudeCode, "整理清单", 35, "开店和打烊分成两栏，新同事更好找。")
            ping(28, .codex, "核对晚班", 45, "还缺周五的交班表，拿到就能接着核对啦。", .blocked)
            begin("品牌设计", "整理夏季包装配色")
            ping(150, .claudeCode, "包装设计试色", 20, "先试了三组配色。")
            ping(108, .dsh, "核对色号", 35, "三组色号都对过了。")
            ping(76, .codex, "排版", 50, "两版色卡排好了，等纸样到了就能对照。")
            ping(49, .antigravity, "等打样", 60, "两版色卡都收好啦，等明天的纸样到了再继续。", .paused)

            begin("Limix", "工作台切换门店后同步更新数据范围")
            update.mr = "!538"
            ping(18, .codex, label(.deploy), 54, "第一台已更新，接下来核对第二台的门店数据。")

            begin("Meridian", "录下菜单栏切号和额度刷新全过程")
            ping(30, .codex, label(.check), 46, "切换账号的几条路径都走通了。")
            ping(13, .antigravity, label(.verify), 68, "切号前后都录下来了，再看看小窗口里的提示。")

            begin("Limix", "修复跨月排班的日期偏移")
            update.branch = "fix/month"
            ping(6, .codex, label(.tokyo), 89, "五项检查已过四项，最后一项还在跑。")

            begin("Limix", "合入知识库可见范围调整")
            update.mr = "!525"
            ping(12, .antigravity, label(.tokyo), 86, "五项都过啦，交给 Codex 合入。")
            ping(7, .codex, label(.ci), 96, "排在下一班，合入后我再确认一次权限。")

            begin("茶店", "核对新店首周销售日报")
            ping(21, .antigravity, label(.check), 40, "还差两家新店的明细，拿到就能接着核对。", .blocked)
        }
        return FactorySnapshot(histories + [history], rules: legacyConfig.projects)
    }
}
