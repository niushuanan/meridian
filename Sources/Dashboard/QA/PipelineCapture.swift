#if !RELEASE_BUNDLE
import SwiftUI
import Instrument
import WorkbenchCore

extension Capture {
    // The chart suite orders this window behind other apps. Bring the isolated
    // window back into view before waiting for ImageIO to deliver the first frame.
    static func openMedia(_ window: NSWindow, _ state: DeliveryState, _ key: String) async throws {
        window.orderFrontRegardless()
        try await click(window, key)
        try await settle(window)
        try require(frame(window, "close-media") != nil && frame(window, "media-canvas") != nil, "灯箱尚未显示")
        guard let player = state.preview?.player else { throw Problem("验收预览没有打开") }
        let deadline = ContinuousClock.now + .seconds(2)
        while player.image == nil && !player.failed && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try require(state.windowVisible, "验收窗口被遮挡，播放已暂停")
        try require(player.image != nil, "灯箱未载入首帧")
    }

    static func closeDrawer(_ window: NSWindow, _ state: DeliveryState) async throws {
        // The moving drawer can outlast the ordinary click interval.
        try await settle(window)
        try await click(window, "关闭任务详情")
        try await settle(window)
        try require(state.selected == nil && frame(window, "decision-drawer") == nil, "抽屉尚未收起")
    }

    static func pipeline(_ model: Workspace, _ controller: DashboardWindow, _ directory: URL, _ temp: URL,
                         _ shot: (String) async throws -> Void) async throws {
        let state = model.delivery
        let window = controller.window
        let workflow = model.config.value.workflow
        let first = "column-" + workflow.entry.rawValue
        let terminal = "column-" + workflow.terminal.rawValue
        window.setContentSize(wide)
        state.data = FactorySnapshot(state.data.tasks.filter { $0.state == .working }.map(\.events))
        model.navigate(.pipeline)
        state.tab = .timeline
        try await settle(window)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        // Compact capture runs later, so keep the samples for the whole capture session.
        let media = try await Scenes.demoMedia(state, window: window, folder: temp)
        let original = Scenes.factory(media: media)
        state.data = original
        try await shot("v8-timeline-wide")
        try await openMedia(window, state, "queue-media-work-0-1")
        try require(state.preview?.index == 1 && state.selected == nil, "时间线未定位到第二张图")
        try await click(window, "close-media")
        try await settle(window)
        try await click(window, ["expand-work-0", "expand-work-0", "decision-antigravity"])
        try require(state.launch?.permission == true && frame(window, "accessibility-settings") != nil, "缺少辅助功能引导")
        try await shot("v8-launch-wide")
        try await click(window, "launch-toast")
        try require(state.launch == nil, "打开提示没有关闭")
        try await click(window, "queue-work-0-codex")
        try require(state.launch?.client == .codex && state.launch?.failed == false, "Codex 线程入口无响应")
        try await shot("v8-codex-wide")
        let dismissDeadline = ContinuousClock.now + .seconds(3.5)
        while state.launch != nil && ContinuousClock.now < dismissDeadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        try require(state.launch == nil, "Codex 提示没有自动收起")
        try await click(window, "1h")
        try require(state.feedRange == 0, "播报窗口未切换")
        try await click(window, "今日")
        try require(state.feedRange == 2, "今日播报未切换")
        try await click(window, ["3h", "focus-working"])
        try require(state.queue.count == 3 && state.queue.allSatisfy { $0.state == .working }, "进行中筛选没有生效")
        try await click(window, ["focus-working", "交付总览"])
        try require(state.tab == .factory && state.layout == 0, "交付总览没有默认打开环节看板")
        try require(state.queue.count == 4 && state.completedToday.count == 2 &&
                    state.overviewItems.count == 6 && state.completedToday.allSatisfy { $0.latest.stage == state.workflow.terminal },
                    "看板未同时显示在办任务与今日交付")
        state.data = Scenes.factory(withHolds: true, media: media)
        try await settle(window)
        try await shot("v8-stages-wide")
        try require(workflow.stages.prefix(4).allSatisfy { frame(window, "column-" + $0.id) != nil }, "前四列未显示")
        try await click(window, "stage-work-1-codex")
        try require(state.launch?.client == .codex && state.selected == nil, "看板 Codex 跳转触发了抽屉")
        try await click(window, ["launch-toast", "stage-work-1-antigravity"])
        try require(state.launch?.client == .antigravity && state.selected == nil, "看板没有正确唤起 Antigravity")
        try await shot("v8-stages-launch-wide")
        try await click(window, "launch-toast")
        try await scroll(window, at: first, dx: 1600)
        try require(frame(window, "column-" + (workflow.outside?.id ?? workflow.terminal.rawValue)) != nil && frame(window, terminal) != nil, "未滚动到外轨")
        state.stageFocusID = state.workflow.terminal.rawValue
        try await settle(window)
        try await shot("v8-stages-late-wide")
        try require(frame(window, "column-" + (workflow.approval ?? workflow.entry).rawValue) != nil && frame(window, terminal) != nil, "无法查看后四列")
        let demo = try MediaRecording(directory.appending(path: "v8-media-review.gif"), window: window, count: 11)
        try demo.frame(1.1)
        try await openMedia(window, state, "stage-media-work-0-1")
        try require(state.preview?.index == 1 && state.selected == nil, "看板贴图串到了抽屉")
        try demo.frame(1.1)
        try await click(window, x: 65, y: 230)
        try await settle(window)
        try require(state.preview == nil, "点遮罩未关闭灯箱")
        try await click(window, "stage-work-0")
        try require(state.inspected?.id == "work-0", "看板没有打开对应任务")
        try await shot("v8-drawer-wide")
        try demo.frame(1.2)
        try await openMedia(window, state, "gallery-0")
        guard let preview = state.preview else { throw Problem("未打开动图灯箱") }
        try await shot("v8-lightbox-wide")
        try require(preview.player.image != nil && preview.player.info?.count == 6 &&
                    frame(window, "media-finish") != nil, "宽窗动图、收工按钮缺失")
        try demo.frame(0.9)
        try await click(window, "2×")
        try await Task.sleep(for: .milliseconds(720))
        try demo.frame(0.7)
        if preview.player.playing { try await click(window, "media-play") }
        try demo.frame(0.6)
        try await click(window, "media-next")
        try demo.frame(0.8)
        for (film, duration) in [("film-1", 1.0), ("film-2", 1.0), ("film-0", 0.9)] {
            try await click(window, film)
            try demo.frame(duration)
        }
        try await click(window, "close-media")
        try await settle(window)
        try require(state.inspected?.id == "work-0", "关闭灯箱没有回到抽屉")
        try demo.frame(0.8)
        try demo.finish()
        try require(frame(window, "decision-drawer")?.width == 400, "决策抽屉宽度不是 400pt")
        try await dropdown(controller, at: "更多操作", name: "v8-drawer-more-wide", directory, width: 248)
        try await click(window, "drawer-codex")
        try require(state.launch?.client == .codex, "抽屉底部的 Codex 入口无响应")
        try await click(window, "launch-toast")
        try await closeDrawer(window, state)
        try await click(window, ["项目车间", "focus-needs_you", "\(state.workflow.stages.count) 环节"])
        try require(state.tab == .factory && state.queue.map(\.id) == ["work-0"] &&
                    frame(window, "stage-work-0") != nil, "从车间切回看板时没有显示匹配的拍板任务")
        try await shot("v8-stages-filtered-wide")
        try await click(window, ["focus-needs_you", "项目车间"])
        // Let the spring finish blending the metrics before sampling their exact colors.
        try await settle(window)
        try await shot("v8-factory-wide")
        try require(state.layout == 1 && frame(window, "近 7 天搞定") != nil, "项目车间缺少滚动 7 天交付数")
        try await click(window, "factory-work-0")
        try require(state.inspected?.id == "work-0", "车间没有打开对应任务")
        try await closeDrawer(window, state)
        state.data = original
        try await click(window, "按状态")
        try await shot("v8-status-wide")
        try require(state.layout == 2, "状态分列没有生效")
        try await click(window, "\(state.workflow.stages.count) 环节")
        try require(state.layout == 0, "无法切回环节看板")
        try await click(window, "历史交付")
        try await shot("v8-history-wide")
        try await click(window, "history-work-4-antigravity")
        try require(state.launch?.client == .antigravity, "历史交付丢失了 Antigravity 来源")
        try await click(window, ["launch-toast", "history-work-4"])
        try require(state.inspected?.id == "work-4", "未打开交付详情")
        try await settle(window)
        try await openMedia(window, state, "gallery-0")
        try require(frame(window, "media-finish") == nil, "历史回放不应显示收工按钮")
        try await click(window, "close-media")
        try await settle(window)
        try await closeDrawer(window, state)
        try await click(window, "工作总结")
        try require(state.tab == .digest && state.summaryWindow.rollingHours == nil, "没有切到自然日总结")
        try await shot("v8-summary-wide")
        try await click(window, "digest-work-0-codex")
        try require(state.launch?.client == .codex, "工作总结丢失了 Codex 来源")
        try await click(window, ["launch-toast", "上一期"])
        try require(state.offset == -1, "总结没有回到上一期")
        try await click(window, "下一期")
        model.handle(Message.destination(URL(string: "meridian://digest?hours=24")!)!)
        try await settle(window)
        try await shot("v8-summary-24h-wide")
        try require(state.summaryWindow.rollingHours == 24 && frame(window, "上一期") == nil, "总结没有切到近 24 小时")
        try await click(window, ["今日", "时间线"])
        try await completedShift(state, window, shot)
        state.data = FactorySnapshot()
        try await shot("v8-empty-wide")
        state.data = original
        window.setContentSize(DashboardWindow.standard)
        try await shot("v8-timeline")
        try await dropdown(controller, at: "pipeline-project", name: "v8-project", directory, width: 248)
    }

    private static func completedShift(_ state: DeliveryState, _ window: NSWindow,
                                       _ shot: (String) async throws -> Void) async throws {
        state.data = try Scenes.completedShift()
        try await settle(window)
        try await shot("v8-idle-timeline-wide")
        try require(state.activeCount == 0 && state.completedToday.count == 15 &&
                    frame(window, "queue-idle") != nil && frame(window, "today-fold") != nil &&
                    frame(window, "queue-shift-14") == nil, "时间线没有收起凌晨的交付")
        try await click(window, "today-fold")
        try await shot("v8-expanded-wide")
        try require(frame(window, "queue-shift-14") != nil && frame(window, "finish-shift-14") == nil,
                    "展开后缺少最新成果或误显收工按钮")
        try await click(window, "today-fold")
        try await settle(window)
        try require(frame(window, "queue-shift-14") == nil, "汇总没有折回")
        try await click(window, "focus-done")
        try require(frame(window, "queue-shift-14") != nil && frame(window, "today-fold") == nil,
                    "顶部今日搞定没有直接展开")
        try await click(window, "focus-done")
        try require(frame(window, "today-fold") != nil && frame(window, "queue-shift-14") == nil, "取消筛选后未收起")
        try await click(window, "交付总览")
        try await settle(window)
        for (index, layout) in ["\(state.workflow.stages.count) 环节", "项目车间", "按状态"].enumerated() {
            if index > 0 { try await click(window, layout) }
            let initial = index == 0 ? "stage-shift-14" : "factory-idle"
            try require(frame(window, initial) != nil && state.queue.isEmpty, "\(layout) 今日成果显示错误")
            if index != 2 { try await shot(index == 0 ? "v8-idle-stages-wide" : "v8-idle-workshop-wide") }
            try await click(window, "focus-done")
            try await settle(window)
            let card = index == 0 ? "stage-shift-14" : "factory-shift-14"
            try require(state.tab == .factory && state.layout == index && state.queue.count == 15 &&
                        frame(window, card) != nil, "\(layout) 不能就地查看今日成果")
            if index == 0 { try await shot("v8-stages-done-wide") }
            try await click(window, "focus-done")
            try require(state.filter == nil && state.queue.isEmpty, "\(layout) 取消筛选后仍有已收工任务")
            // Card removal uses the board spring, which outlasts the normal click interval.
            try await settle(window)
            try require(frame(window, initial) != nil, "\(layout) 未恢复默认视图")
        }
        try await click(window, ["\(state.workflow.stages.count) 环节", "时间线"])
    }

    static func compactPipeline(_ model: Workspace, _ window: NSWindow, _ shot: (String) async throws -> Void) async throws {
        let state = model.delivery
        model.navigate(.pipeline)
        state.tab = .timeline
        try await shot("v8-timeline-compact")
        state.compactPage = 1
        try await shot("v8-feed-compact")
        state.compactPage = 0
        state.tab = .factory
        try await shot("v8-stages-compact")
        state.layout = 1
        try await Task.sleep(for: .milliseconds(150))
        try await shot("v8-factory-compact")
        state.selected = "work-0"
        try await settle(window)
        try await shot("v8-drawer-compact")
        try await openMedia(window, state, "gallery-0")
        try await shot("v8-lightbox-compact")
        try require(state.preview?.player.image != nil && frame(window, "media-finish") != nil, "紧凑窗验收入口缺失")
        try await click(window, "close-media")
        try await settle(window)
        state.selected = nil
        state.tab = .digest
        try await Task.sleep(for: .milliseconds(150))
        try await shot("v8-summary-compact")
    }
}
#endif
