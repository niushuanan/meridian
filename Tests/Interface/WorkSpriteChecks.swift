import SwiftUI
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testWorkSprites(_ work: URL) async throws {
        let nod = SpriteClips.smilingNod(0.22)
        try require(nod.smile == 1 && nod.pitch < 0 && SpriteClips.smilingNod(0.62).squash == 0,
                    "静态点头没有回到原位")
        let reading = SpriteClips.workPose(.working, at: 0)
        let nextLine = SpriteClips.workPose(.working, at: 1.8)
        try require(reading.focus == 1 && nextLine.yaw > reading.yaw && nextLine.pitch < reading.pitch,
                    "双行扫读没有换行")
        let middle = WorkSpriteArt(state: .needsYou, time: 0.5, previous: .working, mix: 0.5).pose
        try require(middle.focus == 0.5 && middle.lift == 0.25 && middle.curious == 0.375, "切换时没有混合眼神")
        let model = Scenes.make()
        model.navigate(.pipeline)
        let state = model.delivery
        state.data = Scenes.factory(withHolds: true)
        let controller = DashboardWindow(model, size: Capture.wide)
        let window = controller.window
        controller.show(activate: false)
        Capture.isolatePointer(in: window)
        window.level = .floating
        window.orderFrontRegardless()
        defer { window.close() }
        guard let root = window.contentView?.superview else { throw Problem("缺少看板窗口") }
        try await Capture.settle(window)
        // The test window has only an 8pt strip on-screen. Exercise the normal visibility input.
        model.setWindowVisible(true)
        try await Capture.settle(window)
        try require(state.overviewItems.count == state.activeCount + 2 && state.completedToday.count == 2 &&
                    state.completedToday.allSatisfy { $0.latest.stage == .delivered && $0.elapsed > 60 && $0.latest.progress == 100 },
                    "已交付没有正确显示今日记录与总耗时")
        try Capture.save(root, work, "stages-01-04-wide")
        let clock = state.spriteClock
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        func clockMatchesMotion() -> Bool { reduced ? clock.viewers == 0 : clock.viewers > 0 }
        try require(clockMatchesMotion(), "看板订阅数与系统动效设置不符")
        try await Capture.click(window, "sprite-work-1")
        try require(state.launch?.client == .codex && state.selected == nil, "正在忙活没有直接打开当前会话")
        try await Capture.click(window, "launch-toast")
        for id in ["work-21", "work-16"] {
            try await Capture.click(window, "sprite-" + id)
            try require(state.selected == id, "卡点或暂停没有打开详情")
            try await Capture.closeDrawer(window, state)
        }
        state.stageFocus = WorkStage.allCases.firstIndex(of: .delivered)
        try await Capture.settle(window)
        try await Capture.settle(window)
        try Capture.save(root, work, "stages-05-08-wide")
        try require(Capture.frame(window, "column-ok") != nil && Capture.frame(window, "column-delivered") != nil &&
                    Capture.frame(window, "stage-work-5") != nil && Capture.frame(window, "finish-work-5") == nil,
                    "后四列没有完整展示，或已交付仍显示收工操作")
        try await Capture.click(window, "sprite-work-0")
        try require(state.inspected?.state == .needsYou, "待拍板精灵没有打开决策抽屉")
        try await Capture.closeDrawer(window, state)
        try await Capture.click(window, "focus-done")
        try await Capture.settle(window)
        try require(state.filter == .done && state.stageFocus == WorkStage.allCases.firstIndex(of: .delivered) &&
                    state.overviewItems.count == 2 && clock.viewers == 0, "今日搞定未聚焦 08 或静态精灵还有动画帧")
        try Capture.save(root, work, "stages-done-wide")
        try await Capture.click(window, "focus-done")
        try await Capture.settle(window)
        try require(state.filter == nil && clockMatchesMotion(), "取消筛选后时钟状态错误")
        model.setWindowVisible(false)
        try await checkStopped(clock, window)
        model.setWindowVisible(true)
        try await Capture.settle(window)
        try require(clockMatchesMotion(), "恢复窗口后时钟状态错误")
        model.navigate(.board)
        try await checkStopped(clock, window)
        window.orderOut(nil)
        let closed = state.completedToday.map(\.events)
        state.data = FactorySnapshot(closed)
        try require(state.stageFocus == WorkStage.allCases.firstIndex(of: .delivered), "全部收工后没有显示第八列")
        var report = WorkUpdate()
        report.id = "daily-review"
        report.project = "Meridian"
        report.title = "整理今日工作简报"
        report.client = .codex
        report.stage = .other
        state.data = FactorySnapshot(closed + [[try report.event(after: [], at: Scenes.now)]])
        try require(state.stageFocus == WorkStage.allCases.firstIndex(of: .other) && state.overviewItems.count == 3,
                    "新来的外轨任务被已交付列挡住")
        try await recordSprites(work, reduced: reduced)
        print("PASS Work sprites · 8 stages, direct session, decision drawer, blocked, paused, today, occlusion and navigation")
    }

    private func checkStopped(_ clock: WorkSpriteClock, _ window: NSWindow) async throws {
        try await Capture.settle(window)
        let stopped = clock.time
        try await Task.sleep(for: .milliseconds(130))
        try require(clock.viewers == 0 && clock.time == stopped, "不可见时还有精灵在刷新")
    }

    private func recordSprites(_ work: URL, reduced: Bool) async throws {
        let state = Scenes.make().delivery
        state.visible = true
        var rows = Scenes.factory(withHolds: true).tasks.filter { SpriteSample.ids.contains($0.id) }.map(\.events)
        var sample = WorkUpdate()
        sample.id = "review"
        sample.title = "门店排班按周导出"
        sample.project = "acme-web"
        sample.client = .codex
        sample.conversation = rows[0][0].source.conversation
        sample.stage = .code
        sample.progress = 45
        sample.note = "正在调整每周的日期和班次排列。"
        rows.append([])
        func report(_ kind: WorkState, minutes: Int) throws {
            let index = rows.count - 1
            sample.state = kind
            var event = try sample.event(after: rows[index], at: Scenes.now.addingTimeInterval(-Double(minutes * 60)))
            event.id = Int64(500 + rows[index].count)
            rows[index].append(event)
            state.data = FactorySnapshot(rows)
        }
        try report(.working, minutes: 24)
        let size = CGSize(width: 600, height: 320)
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hasShadow = false
        let view = NSHostingView(rootView: SpriteSample(state: state))
        panel.contentView = view
        Capture.isolatePointer(in: panel)
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil); panel.contentView = nil }
        try await Capture.settle(panel)
        try require(state.spriteClock.viewers == (reduced ? 0 : 6), "五色样本的动态订阅数错误 \(state.spriteClock.viewers)")
        let film = try NativeFilm(work, "work-sprites", frames: 108)
        let start = CACurrentMediaTime()
        for index in 0..<108 {
            if index == 32 {
                sample.stage = .ok
                sample.progress = 80
                sample.ask = "导出样张已就绪，可以发布了吗？"
                sample.note = "已核对整周排班。"
                try report(.needsYou, minutes: 6)
            } else if index == 73 {
                sample.stage = nil
                sample.ask = nil
                sample.progress = nil
                sample.note = "已发布，导出文件按周分组。"
                try report(.done, minutes: 0)
            }
            let target = start + Double(index + 1) * 0.05
            try await Task.sleep(for: .seconds(max(0.005, target - CACurrentMediaTime())))
            if index == 35 || index == 76 {
                guard let task = state.data.tasks.first(where: { $0.id == "review" }),
                      let change = state.spriteClock.change(for: task, at: CACurrentMediaTime()) else {
                    throw Problem("换列后丢失上个状态")
                }
                try require(change.previous == (index == 35 ? .working : .needsYou), "换列前状态不符")
            }
            try autoreleasepool {
                let frame = try NativeFilm.image(view)
                film.add(frame, delay: 0.05)
                if index == 26 {
                    try NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:])?
                        .write(to: work.appending(path: "work-tools.png"))
                }
            }
        }
        try film.finish()
        try require(state.spriteClock.viewers == (reduced ? 0 : 4), "已交付精灵没有回到静态")
        state.visible = false
        try await checkStopped(state.spriteClock, panel)
    }
}

private struct SpriteSample: View {
    static let ids = ["work-1", "work-0", "work-21", "work-16", "work-5"]
    let state: DeliveryState
    var body: some View {
        VStack(spacing: 15) {
            HStack(spacing: 0) {
                ForEach(Self.ids, id: \.self) { id in
                    if let item = state.data.tasks.first(where: { $0.id == id }) {
                        VStack(spacing: 6) {
                            WorkStateSprite(state: state, item: item, size: 68)
                            Text(item.state.label).ui(12, .medium, Theme.ink2)
                        }.frame(maxWidth: .infinity)
                    }
                }
            }
            if let task = state.data.tasks.first(where: { $0.id == "review" }) {
                HStack(spacing: 0) {
                    StageCard(state: state, item: task).frame(width: 274)
                    VStack(spacing: 8) {
                        WorkStateSprite(state: state, item: task, size: 88)
                        StageCaption(stage: task.latest.stage)
                    }.frame(width: 190)
                }.frame(height: 170)
            }
        }
        .padding(.horizontal, 24).frame(width: 600, height: 320)
        .background(Theme.grouped).environment(\.factoryAnimating, state.visible)
    }
}
