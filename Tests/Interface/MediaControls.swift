import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testMediaControls(_ root: URL) async throws {
        try await testPreviewUpdates(root.appending(path: "refresh"))
        let sample = try MediaFixture(root)
        let ledger = FactoryLedger(root: root)
        var input = WorkUpdate()
        input.project = "Meridian"
        input.title = "验收任务详情切换"
        input.client = .codex
        input.media = [WorkMedia(path: sample.gif.path), WorkMedia(path: sample.png.path)]
        let saved = try ledger.append(input)
        try sample.discardOriginals()

        let model = Workspace(profile: nil, root: root)
        let state = model.delivery
        state.start()
        await state.reload().value
        model.navigate(.pipeline)
        let controller = DashboardWindow(model)
        let window = controller.window
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        defer { window.close() }
        func press(_ text: String, _ code: UInt16) async throws {
            NSApp.sendEvent(key(text, code: code, cmd: false, window))
            try await Capture.settle(window)
        }

        try await Capture.settle(window)
        try await Capture.openMedia(window, state, "queue-media-" + saved.taskID + "-0")
        guard let preview = state.preview else { throw Problem("普通任务的验收图未打开") }
        let player = preview.player
        try require(player.image != nil && player.info?.width == 320 && player.info?.height == 200 &&
                    player.info?.count == 6 && abs((player.info?.duration ?? 0) - 1.1) < 0.01, "GIF 尺寸或帧间隔有误")
        if !player.playing { try await Capture.click(window, "media-play") }
        let index = player.index
        try await Task.sleep(for: .milliseconds(340))
        try require(player.index != index, "动画没有前进")
        try await press(" ", 49)
        try require(!player.playing, "空格未暂停")
        try await Capture.click(window, "2×")
        try require(player.rate == 2, "倍速未切换")
        try await Capture.click(window, "0.5×")
        try require(player.rate == 0.5, "慢放未生效")
        try await Capture.drag(window, chart: "media", to: 0.55)
        try require(!player.playing && player.index == 3, "拖动未定位到目标帧")
        try await press(",", 43)
        try require(player.index == 2, "未回到上一帧")
        try await Capture.click(window, "media-next")
        try require(player.index == 3, "未切到下一帧")
        try await checkPosition(state, player, window)
        try await Capture.click(window, "media-canvas")
        try require(player.playing, "点击画面未继续播放")
        try await press("\u{f703}", 124)
        try require(preview.index == 1 && !player.playing && player.image != nil &&
                    Capture.frame(window, "media-play") == nil, "截图仍有播放条")
        try await press("\u{f702}", 123)
        try require(preview.index == 0 && player.info?.count == 6, "左键未返回 GIF")
        try await press("\u{1b}", 53)
        try require(state.preview == nil && !player.playing && player.image == nil, "关闭后仍有动画")
        try await Capture.click(window, "queue-" + saved.taskID)
        try await Capture.settle(window)
        try await Capture.openMedia(window, state, "gallery-0")
        try await press("\u{1b}", 53)
        try require(state.preview == nil && state.selected == saved.taskID, "Esc 误关了详情")
        try await Capture.openMedia(window, state, "gallery-0")
        try await Capture.click(window, "media-finish")
        await state.reload().value
        try require(state.preview == nil && state.selected == nil && state.history.first?.media == saved.media &&
                    state.history.first?.events.count == 2, "验收收工没有保留附件或关闭预览")
        try await Capture.click(window, "历史交付")
        try await Capture.click(window, "history-" + saved.taskID)
        try await Capture.settle(window)
        try await Capture.openMedia(window, state, "gallery-0")
        guard let replay = state.preview else { throw Problem("历史交付没有回放") }
        try require(Capture.frame(window, "media-finish") == nil, "已交付还显示收工按钮")
        model.navigate(.token)
        try require(!replay.player.playing && replay.player.image == nil && state.preview == nil, "切页后仍有播放任务")
        print("PASS Media controls · archive, play, speed, scrub, step, switch, Esc, finish, replay and release")
    }

    private func checkPosition(_ state: DeliveryState, _ player: MediaPlayer, _ window: NSWindow) async throws {
        let start = player.time
        player.toggle()
        try await Task.sleep(for: .milliseconds(70))
        player.speed(1)
        let changed = player.time
        try await Task.sleep(for: .milliseconds(60))
        player.pause()
        try require(changed > start + 0.02 && player.time > changed + 0.04, "变速或暂停丢失了帧内时间")
        let paused = player.time, index = player.index
        state.windowVisible = false
        try require(player.image == nil && player.info == nil, "遮挡后仍占用解码资源")
        try await Capture.settle(window)
        state.windowVisible = true
        try await Capture.settle(window)
        try require(player.image != nil && !player.playing && player.time == paused && player.index == index,
                    "切回窗口时没有停在原帧")
        print("PASS Media timing · speed, pause, occlusion and resume at the same position")
    }

    private func testPreviewUpdates(_ root: URL) async throws {
        let files = try MediaFixture(root)
        let ledger = FactoryLedger(root: root)
        var input = WorkUpdate()
        input.id = "a"
        input.project = "nova-chat"
        input.title = "验收截图"
        input.client = .codex
        input.media = [WorkMedia(path: files.png.path)]
        let first = try ledger.append(input)
        input.id = "b"
        input.title = "另一项任务"
        input.media = []
        try ledger.append(input)
        let state = Workspace(profile: nil, root: root).delivery
        await state.reload().value
        state.project = "nova-chat"
        state.showTask("a")
        guard let original = state.inspected else { throw Problem("找不到原任务") }
        state.present(original, file: first.media[0])
        state.showTask("b")
        try require(state.preview == nil && state.selected == "b", "同项目切任务时残留旧灯箱")
        state.showTask("a")
        state.filter = .working
        state.present(original, file: first.media[0])
        let preview = state.preview
        input.id = "c"
        input.project = "NovaChat"
        try ledger.append(input)
        await state.reload().value
        try require(state.project == "NovaChat" && state.inspected?.id == "a" && state.filter == .working &&
                    state.preview === preview && preview?.item.project == "NovaChat" && preview?.current == first.media[0],
                    "项目改名时丢失筛选、详情或当前预览")
        var revision = WorkUpdate()
        revision.id = "a"
        revision.media = [WorkMedia(path: files.gif.path)]
        revision.rework = true
        let extra = try ledger.append(revision)
        await state.reload().value
        try require(state.preview?.item.media == first.media + extra.media && state.preview?.current == first.media[0],
                    "返工后未更新附件或切走了当前图")
        try await ledger.finish("a")
        await state.reload().value
        try require(state.preview == nil && state.selected == nil, "后台收工未收起当前验收")
        state.tab = .digest
        state.present(original, file: first.media[0])
        try ledger.append(input)
        await state.reload().value
        try require(state.preview?.item.media == first.media && !state.canFinish(original),
                    "其他任务刷新打断了历史总结或混入后续附件")
        state.project = ""
        try require(state.preview == nil && state.filter == nil, "切回全部项目时未清除筛选和预览")
        print("PASS Media refresh · switch tasks, new evidence, external completion and past digest")
    }
}
