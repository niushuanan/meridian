import AppKit
@testable import Instrument
@testable import Dashboard
@testable import WorkbenchCore
@testable import MenuPanel

extension InterfaceChecks {
    // Post only to this runner's AppKit event queue. No global input or Accessibility permission.
    func testClicks() async throws {
        let model = Scenes.make()
        let controller = DashboardWindow(model)
        let window = controller.window
        let previous = NSWorkspace.shared.frontmostApplication
        defer { window.close(); if NSApp.isActive { previous?.activate() } }
        controller.show(activate: true)
        window.makeKey()
        Capture.isolatePointer(in: window)
        try await Capture.settle(window)
        func click(_ name: String) async throws { try await Capture.click(window, name) }
        try require(!model.token.filtersOpen && model.token.openInsights == ["growth"], "Default token view too busy")
        try await click("万/亿")
        try require(model.token.unit == .chinese, "Unit switcher did not select Chinese")
        try await click("M")
        try require(model.token.unit == .million, "Unit switcher did not restore M")
        let statsBefore = Capture.frame(window, "处理总量")
        try await click("token-filters")
        try require(model.token.filtersOpen && Capture.frame(window, "token-filter-panel") != nil &&
                    Capture.frame(window, "处理总量") == statsBefore, "Filter panel did not overlay without shifting content")
        try await click("CNY")
        try require(Capture.frame(window, "处理总量") == statsBefore, "CNY exchange rate shifted page content")
        try await Capture.enterSampleRate(window)
        NSApp.sendEvent(key("\r", code: 36, cmd: false, window))
        try await Capture.settle(window)
        try require(model.token.fx == 7.2, "CNY exchange rate was not applied")
        try await click("USD")
        try require(model.token.fx == nil, "USD exchange rate was not restored")
        try await click("token-filters")
        model.token.position.scrollTo(edge: .bottom)
        try await Capture.settle(window)
        func scrub(_ chart: String, _ result: String, to fraction: CGFloat = 0.72) async throws {
            try await Capture.drag(window, chart: chart, to: fraction)
            try require(Capture.frame(window, result) != nil, "No scrub response in " + chart)
        }
        guard let chart = Capture.frame(window, "scrub-growth"), let label = Capture.frame(window, "growth-today"),
              let history = model.token.report?.journey else { throw Problem("Missing forecast axis") }
        let days = CGFloat(history.count - 1)
        let boundary = chart.minX + chart.width * days / (days + 30)
        try require(abs(label.maxX - boundary) <= 1, "Today label must align with the end of measured history")
        try await scrub("growth", "anchor-growth")
        try await scrub("growth", "readout-forecast", to: 0.99)
        try await click("累计增长与 30 天预测")
        try await click("份额迁移与模型生命周期")
        model.token.position.scrollTo(edge: .bottom)
        try await Capture.settle(window)
        try await scrub("migration", "readout-migration")
        try await click("份额迁移与模型生命周期")
        try await click("成本结构与缓存收益")
        try await click("用量结构与帕累托")
        try require(model.token.openInsights == ["cost", "structure"] && !model.token.filtersOpen, "Disclosure not independent")
        model.token.openInsights = ["growth"]
        model.token.position.scrollTo(edge: .top)
        try await Capture.settle(window)
        try await scrub("bars", "readout-bars")
        try await click("增长节奏")
        try await scrub("rhythm", "anchor-rhythm")
        for (label, mode) in [("平台贡献", RhythmMode.platforms), ("缓存复用", .cache), ("模型调用", .calls), ("用量", .usage)] {
            try await click(label)
            try require(model.token.rhythmMode == mode && !model.token.rhythm.isEmpty, "Growth mode \(mode)")
        }
        try await click("今日时段")
        try await click("每小时")
        try require(model.token.forecastView == 1 && model.token.hourly &&
                    model.token.todayForecast?.hourly.count == 24, "Hourly forecast")
        try await click("累计走势")
        try await scrub("today", "anchor-today")
        try require(model.token.forecastView == 2 && model.token.todayForecast?.cumulative.last?.predicted != nil,
                    "Cumulative forecast")
        try await click("非缓存用量")
        try require(model.token.metric == .fresh && model.token.forecastView == 0, "Second metric did not update the chart")
        try await click("7 天")
        try require(model.token.report?.days.count == 7, "Range control did not apply seven days")
        try await click("累计走势")
        try await scrub("range", "anchor-range")
        for metric in [Metric.cache, .calls, .cost, .total] {
            try await click(metric.name)
            try require(model.token.metric == metric && model.token.forecastView == 2, "Lost cumulative lens for \(metric)")
        }
        try await click("每日趋势")
        try await click("token-filters")
        try await click("每周")
        try require(model.token.grain == 1 && model.token.report?.periods.count == 2, "Natural weeks")
        try await click("每月")
        try require(model.token.grain == 2 && model.token.report?.periods.count == 1, "Natural months")
        try await click("重置")
        try require(model.token.grain == 0 && model.token.range == 1, "Clear conditions must keep the time window")
        try await click("token-filters")
        try await click("30 天")
        try await click("350 天热力图")
        try await scrub("heat", "readout-heat")
        try await Capture.focusForGesture(window)
        try await click("scrub-heat")
        try require(Capture.frame(window, "heat-lock") != nil, "Heatmap click did not lock the day")
        try await Capture.focusForGesture(window)
        try await click("scrub-heat")
        try require(Capture.frame(window, "heat-lock") == nil, "Heatmap second click did not release the day")
        print("PASS Chart scrub · seven native drags including forecast and heatmap")
        try await click("日榜 / 周榜 / 月榜")
        // With both toolbars visible the first page is taller than the viewport.
        model.token.position.scrollTo(id: "ranking", anchor: .bottom)
        try await Capture.settle(window)
        try await click("下一页")
        try require(model.token.ranking?.rows.first?.rank == 11, "Ranking pagination")
        model.token.position.scrollTo(id: "ranking", anchor: .top)
        try await Capture.settle(window)
        try await click("rank-11")
        try require(model.token.ranking?.selected?.rank == 11 && model.token.ranking?.selectedDays.count == 1,
                    "Ranking drill-down did not follow the selected day")
        // Only the native chart drags need foreground focus. Give it back before opening popovers.
        if NSApp.isActive { previous?.activate() }
        try await click("page-1")
        try require(model.page == .accounts, "Account navigation")
        try await click("卡片")
        try require(model.accounts.layout == 1, "Card view not selected")
        try await click("列表")
        model.accounts.list = Scenes.relayAccounts(proxy: true)
        try await Capture.settle(window)
        for col in 1...3 {
            let official = try headerFrame(window, "accounts-col-\(col)")
            let relay = try headerFrame(window, "relay-col-\(col)")
            try require(abs(official.minX - relay.minX) <= 0.5 && abs(official.width - relay.width) <= 0.5,
                        "Account and relay column \(col) misaligned: \(official) vs \(relay)")
        }
        try await checkAutoSwitchPanel(controller)
        let relayBefore = Capture.frame(window, "relay-limix")
        try await click("relay-limix")
        try require(model.accounts.settings.autoSwitchOnLimit && model.accounts.settings.fallbackToRelay &&
                    model.accounts.relayPrompt?.id == "limix" && model.accounts.list.current?.id == "main" &&
                    Capture.frame(window, "relay-switch-dialog") != nil && Capture.frame(window, "relay-limix") == relayBefore,
                    "Policy or relay confirmation changed layout or selected login")
        try await click("cancel-relay-switch")
        try await click("relay-ali")
        try require(!model.accounts.prompting, "A relay requiring a proxy was selectable")
        let original = Capture.frame(window, "remove-relay-limix")
        model.accounts.list = Scenes.relayAccounts(proxy: true, active: true)
        try await Capture.settle(window)
        guard let restore = Capture.frame(window, "restore-official"),
              let remove = Capture.frame(window, "remove-relay-limix") else { throw Problem("Missing relay actions") }
        try require(Capture.frame(window, "sidebar-relay-current") != nil && original?.minX == remove.minX &&
                    restore.maxX + 8 == remove.minX && remove.maxX == Capture.frame(window, "switch-standby")?.maxX,
                    "Relay controls shifted when active")
        try await click("remove-relay-limix")
        try require(!model.accounts.prompting, "Active relay can be removed")
        model.accounts.list = Scenes.accounts()
        try await Capture.settle(window)
        try require(Capture.frame(window, "sidebar-relay-current") == nil, "Relay indicator remained on official login")
        let switchBefore = Capture.frame(window, "switch-standby")
        try await click("switch-standby")
        try require(model.accounts.prompt?.id == "standby" && model.accounts.store == nil &&
                    Capture.frame(window, "account-switch-dialog") != nil &&
                    Capture.frame(window, "switch-standby") == switchBefore, "Switch did not open centered modal without shifting layout")
        try await click("cancel-account-prompt")
        try require(!model.accounts.prompting, "Cancel did not close switch modal")
        try await click("page-\(Page.board.rawValue)")
        try require(model.page == .board, "Board navigation")
        try await click("page-\(Page.agent.rawValue)")
        try await click("dock-open-full")
        try require(model.page == .pipeline, "Pipeline navigation")
        let tabs = DeliveryTab.allCases.map(\.title)
        let frames = try checkPipelineRow(window, collapsed: false)
        for i in tabs.indices {
            try await click(tabs[i])
            let next = try checkPipelineRow(window, collapsed: false)
            try require(model.delivery.tab.rawValue == i && frames == next,
                        "Pipeline header shifted at \(tabs[i])")
            if model.delivery.tab == .digest {
                for hours in DigestWindow.supportedHours {
                    try await click("近 \(hours)h")
                    try require(model.delivery.summaryWindow.rollingHours == hours, "Rolling summary \(hours)h")
                }
                try await click("本周")
                try await click("上一期")
                try require(model.delivery.summaryWindow.granularity == .week && model.delivery.offset == -1,
                            "Weekly history")
                try await click("上一期")
                try require(model.delivery.offset == -1 && !model.delivery.canRetreatSummary,
                            "Digest retreated before earliest delivery")
                try await click("本月")
                try require(model.delivery.summaryWindow.granularity == .month && model.delivery.offset == 0 &&
                            !model.delivery.canRetreatSummary,
                            "Month retained another period's offset")
            }
        }
        try await click("page-\(Page.memory.rawValue)")
        try require(model.page == .memory && model.memory.snapshot != nil, "Memory navigation")
        try await click("搜索或提问")
        try await waitForControl(window, "搜索或提问") { model.commands.visible && window.firstResponder is NSTextView }
        guard model.commands.visible, let editor = window.firstResponder as? NSTextView else {
            throw Problem("Clicking the command bar should focus the search field")
        }
        editor.insertText("切号 backup", replacementRange: editor.selectedRange())
        try await Capture.settle(window)
        try require(model.choices.first?.action == .account("standby"), "Typed query did not filter accounts")
        NSApp.sendEvent(key("\r", code: 36, cmd: false, window))
        try require(model.page == .accounts && !model.commands.visible && model.accounts.prompt?.id == "standby",
                    "Command confirmation")
        print("PASS Input · real clicks, CNY, 5 cumulative metrics, grain, ranking, switch, history, digest jump, source and project filters, memory, typing")
    }
}

extension InterfaceChecks {
    // Reopen the dashboard after queuing, with the simulated client now closed.
    func testCommandIsolation(_ work: URL) async throws {
        let profile = work.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: profile) }
        _ = try AgentFixture.install(at: profile)
        let model = Workspace(profile: profile, root: profile.appending(path: "store"))
        let command = model.commands
        command.connect(to: ConfigDetect.agy)
        let until = ContinuousClock.now + .seconds(6)
        command.open()
        command.query = "same question"
        command.ask(page: .agent, task: "")
        while command.approvals.isEmpty && command.busy && ContinuousClock.now < until {
            try await Task.sleep(for: .milliseconds(10))
        }
        try require(command.approvals.first?.copyText == "first", "No permission before cancellation")
        command.escape()
        try require(!command.visible && command.busy && !command.approvals.isEmpty, "收起命令栏丢失审批")
        command.open()
        command.resetAnswer()
        command.query = "same question"
        command.ask(page: .agent, task: "")
        while command.busy && ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(10)) }
        try require(command.answer == "fresh" && command.issue.isEmpty && command.approvals.isEmpty,
                    "Cancelled events escaped into the next command: \(command.issue)")
        command.query = "start steer"
        command.ask(page: .agent, task: "")
        while command.answer == nil && command.busy && ContinuousClock.now < until {
            try await Task.sleep(for: .milliseconds(10))
        }
        try require(command.canSteer && command.query.isEmpty, "命令栏执行中不能补充指令")
        command.query = "append detail"
        model.submit()
        while command.busy && ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(10)) }
        try require(command.answer == "started appended" && command.issue.isEmpty, "追加指令中断了命令栏回复")

        // Hold the reply at a permission request until the user has begun a follow-up.
        let page = model.page
        command.query = "recommend a task"
        command.ask(page: page, task: "")
        while command.approvals.isEmpty && command.busy && ContinuousClock.now < until {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard command.canSteer, let ticket = model.approvals.items.last else { throw Problem("未收到追问测试的授权请求") }
        command.query = "打开内存"
        model.approvals.decide(ticket.id, .once)
        while command.busy && ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(10)) }
        try require(!command.busy && command.recommendation == "work:previous" && command.query == "打开内存" &&
                    model.choices.map(\.action) == [.ask], "回答刚结束时回车仍会执行旧推荐")
        command.query += "看板"
        model.submit()
        while command.busy && ContinuousClock.now < until { try await Task.sleep(for: .milliseconds(10)) }
        await command.client?.shutdown()
        try require(model.page == page && command.visible && command.answer == "追问已收到。" &&
                    command.query == "打开内存看板" && model.choices.first?.action == .task("current"),
                    "追问被当成导航命令、丢失原会话或遮住了新推荐")
        print("PASS Command bar · Escape, immediate retry, steering, pending follow-up before recommendations")
    }

    func testAccountFlow(_ work: URL) async throws {
        let root = work.appending(path: "ui-accounts-\(UUID().uuidString)")
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: root) }
        let online = root.appending(path: "mock-codex")
        try PrivateFile.directory(online)
        let store = AccountStore(codexHome: online, vault: root.appending(path: "vault"))
        let current = try fakeLogin("studio"), next = try fakeLogin("standby")
        try PrivateFile.replace(store.auth, with: current)
        let input = root.appending(path: "new-login")
        try PrivateFile.replace(input, with: next)
        let target = try store.importLogin(from: input)
        let now = Date()
        let limit = UsageWindow(10800, remaining: 61, reset: now.addingTimeInterval(120))
        try store.cache(Quota([limit], updated: now), for: target)
        func dashboard(running: Bool) -> AccountState {
            let coordinator = SwitchCoordinator(store, running: { running })
            return AccountState(store: store, online: store.auth, now: now, preferences: nil, coordinator: coordinator)
        }
        let first = dashboard(running: true)
        await first.load()
        try require(first.list.current?.saved == false, "First launch should offer to save the login")
        first.updatePolicy { $0.autoSwitchOnLimit = true; $0.preferredRelayID = "limix" }
        try require(try store.settings().preferredRelayID == "limix", "The shared policy was not persisted")
        try store.updateSettings { $0.fallbackToRelay = true }
        await first.tick(now)
        try require(first.settings.fallbackToRelay && first.settings.autoSwitchOnLimit, "Shared policy failed to reload")
        first.storeCurrent()
        await first.finish()
        guard first.list.current?.saved == true, let card = first.cards.first(where: { $0.id == target }) else {
            throw Problem("Archiving the active account lost the selected login")
        }
        first.choose(card)
        first.confirm(card, policy: .later)
        await first.finish()
        try require(first.pending == target && first.prompt == nil && first.list.current?.id != target,
                    "Switch should wait for the running client")
        try require(try PrivateFile.read(store.auth) == current, "Queuing changed the active login")
        let second = dashboard(running: false)
        var updates = [Message]()
        second.onUpdate = { updates.append($0) }
        await second.load()
        try require(second.pending == target, "Reopened account view lost the reservation")
        await second.tick(now)
        try require(second.pending.isEmpty && second.list.current?.id == target && second.list.lastBackup != nil,
                    "The dashboard did not complete the reservation")
        try require(try PrivateFile.read(store.auth) == next, "Confirmed login was not saved")
        let active = updates.last?.accounts?.first
        try require(updates.contains { $0.status == .changed } && active?.id == target && active?.title == "s•••" &&
                    active?.current == true && active?.windows.first?.left == 61, "Menu summary did not follow the switch")
        await second.tick(now.addingTimeInterval(121))
        try require(second.list.current?.quota == nil && updates.last?.accounts?.first?.windows.isEmpty == true,
                    "Expired quota should disappear from the menu and dashboard")
        print("PASS Account UI · temporary vault, queued switch, reopen, backup, masked menu and quota expiry")
    }
}
