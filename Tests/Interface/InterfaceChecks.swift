import AppKit
import SwiftUI
@testable import Instrument
@testable import WorkbenchCore
@testable import Dashboard
@testable import MenuPanel

@main @MainActor final class InterfaceChecks: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .aqua)
        let delegate = InterfaceChecks()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            do {
                let work = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                try require(work.lastPathComponent == "work" &&
                            work.deletingLastPathComponent().lastPathComponent.hasPrefix("meridian-checks."),
                            "Only run in the private test directory")
                let app = URL(fileURLWithPath: CommandLine.arguments[1])
                if CommandLine.arguments.contains("--factory") {
                    try await testFactoryNotifications(work)
                    try testViews()
                    try testPanelFields()
                } else if CommandLine.arguments.contains("--capture") {
                    try await Task.detached {
                        try Screens.check(SampleProcessExecutor(work: work, executable: app), keep: true)
                    }.value
                } else if CommandLine.arguments.contains("--brand-proof") {
                    try BrandChecks.run(proof: work.appending(path: "brands.png"))
                } else if CommandLine.arguments.contains("--benchmark") {
                    try await TabSwitchBenchmark.run()
                } else if CommandLine.arguments.contains("--measure") {
                    try await testPanelRotation(measureIdle: true)
                    try await Task.detached { try IdleSample.measure(app) }.value
                } else {
                    try await testVisibility(work)
                    try await testNavigation()
                    try await testClicks()
                    try await testControls()
                    try await testRotations()
                    try await testPipelineToolbar()
                    try await testDeliveryKeys()
                    try await testTitleAlignment()
                    try await testAccountFlow(work)
                    try await testRelayControls()
                    try await testQuotaRefresh(work)
                    try await testFactoryNotifications(work)
                    try testPalette()
                    try testViews()
                    try await testAnalysisState()
                    try testPanelFields()
                    try BrandChecks.run(proof: nil)
                    try await Task.detached {
                        let sample = SampleProcessExecutor(work: work, executable: app)
                        try ResidentProbe.check(sample)
                        try Screens.check(sample)
                    }.value
                }
                exit(0)
            } catch {
                FileHandle.standardError.write(Data(("FAIL · \(error.localizedDescription)\n").utf8))
                exit(1)
            }
        }
    }

    func key(_ key: String, code: UInt16, cmd: Bool, _ window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: cmd ? [.command] : [],
                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                         context: nil, characters: key, charactersIgnoringModifiers: key,
                         isARepeat: false, keyCode: code)!
    }

    func testNavigation() async throws {
        let model = Scenes.make()
        let controller = DashboardWindow(model)
        let window = controller.window
        controller.show(activate: false)
        try await Capture.settle(window)
        try require(window.frame.size == DashboardWindow.standard && window.minSize == DashboardWindow.compact,
                    "Default \(window.frame) · host \(controller.host.frame) · minimum \(window.minSize)")
        func stack(in view: NSView) -> MountedPages.Stack? {
            if let host = view as? MountedPages.Stack { return host }
            for child in view.subviews {
                if let host = stack(in: child) { return host }
            }
            return nil
        }
        guard let host = stack(in: controller.host), let first = host.subviews.first else {
            throw Problem("No dashboard page")
        }
        try require(host.subviews.count == 1 && !first.isHidden, "Unvisited tabs mounted at launch")
        try await checkTitleBar(window, model)
        let state = model.commands
        func type(_ value: String, _ code: UInt16, cmd: Bool = false) {
            NSApp.sendEvent(key(value, code: code, cmd: cmd, window))
        }
        for page in Page.allCases {
            type(String(page.rawValue + 1), 18, cmd: true)
            try require(model.page == page, "Page shortcut failed for \(page)")
            type("k", 40, cmd: true)
            try await Capture.settle(window)
            try require(state.visible && model.page == page, "⌘K changed the underlying page")
            try require(host.subviews.count == page.rawValue + 1 && host.subviews.first === first &&
                        host.subviews.filter { !$0.isHidden }.count == 1 && !host.subviews.last!.isHidden,
                        "Inactive page still visible or an existing host was replaced")
            type("\u{1B}", 53)
            try require(!state.visible, "Escape did not dismiss commands")
        }
        type("k", 40, cmd: true)
        type("\u{F701}", 125)
        try require(state.index == 1, "Next command")
        type("\u{F700}", 126)
        try require(state.index == 0, "Previous command")
        state.query = "交付"
        type("\r", 36)
        try require(model.page == .pipeline && !state.visible, "Return did not open search result")
        model.handle(Message.destination(URL(string: "meridian://digest?period=week&offset=-1")!)!)
        window.miniaturize(nil)
        try await Capture.settle(window)
        try require(window.isMiniaturized, "Window did not minimize")
        model.handle(Message(.open))
        controller.show(activate: false)
        try await Capture.settle(window)
        try require(!window.isMiniaturized && model.page == .pipeline && model.delivery.tab == .digest &&
                    model.delivery.summaryWindow.granularity == .week && model.delivery.offset == -1,
                    "Reopen lost the selected page or work period")
        type("k", 40, cmd: true)
        state.query = "今天消耗快吗？"
        try require(model.choices.map(\.action) == [.ask] && state.option == .kimi && state.access == .confirm, "Question routing or DSH default")
        type("\r", 36)
        try require(state.visible && !state.issue.isEmpty && !state.busy, "Offline question should permit retry")
        Scenes.answer(model)
        type("\u{1B}", 53)
        try require(state.visible && state.query.isEmpty && state.answer == nil, "Escape must return to commands")
        type("\u{1B}", 53)
        try require(!state.visible, "Second escape should dismiss the palette")
        Scenes.answer(model)
        try require(state.steps.count == 3 && model.choices.first?.action == .account("standby"),
                    "Evidence or recommended command is wrong")
        type("\r", 36)
        try require(model.page == .accounts && model.accounts.prompt?.id == "standby" &&
                    model.accounts.list.current?.id == "main" && model.accounts.store == nil,
                    "A recommendation must only open confirmation")
        type("\u{1B}", 53)
        try require(model.accounts.prompt == nil, "Cancelled switch must leave no prompt")
        var closed = false
        controller.closed = { closed = true }
        var requested = false
        controller.requestQuit = { requested = true }
        type("q", 12, cmd: true)
        try require(requested && !closed, "Paired ⌘Q must ask the resident to terminate")
        requested = false
        type("w", 13, cmd: true)
        try require(closed && !requested, "⌘W must only close the NSWindow")
        print("PASS Navigation · four pages, ⌘K, minimize and restore, preserved work period, safe recommendation, ⌘Q and ⌘W")
    }

    private func checkTitleBar(_ window: NSWindow, _ model: Workspace) async throws {
        guard let host = window.contentView?.superview else { throw Problem("No window content") }
        func hit(_ point: NSPoint) -> NSView? {
            host.hitTest(host.convert(point, from: nil))
        }
        func handle(_ x: CGFloat, _ y: CGFloat) -> Bool {
            hit(NSPoint(x: x, y: window.frame.height - y)) is WindowHandle.Handle
        }
        for size in [DashboardWindow.compact, DashboardWindow.standard] {
            window.setContentSize(size)
            try await Capture.settle(window)
            guard window.frame.size == size, let mark = Capture.frame(window, "sidebar-mark"),
                  let name = Capture.frame(window, "sidebar-name"), let search = Capture.frame(window, "搜索或提问") else {
                throw Problem("Missing sidebar layout at \(size) · window \(window.frame)")
            }
            var buttonsBottom: CGFloat = 0
            for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = window.standardWindowButton(kind), !button.isHiddenOrHasHiddenAncestor,
                      !button.bounds.isEmpty else { throw Problem("Missing window button \(kind) at \(size)") }
                let rect = button.convert(button.bounds, to: nil)
                // AppKit measures from the bottom. Capture.frame measures from the top.
                buttonsBottom = max(buttonsBottom, window.frame.height - rect.minY)
                try require(hit(NSPoint(x: rect.midX, y: rect.midY))?.isDescendant(of: button) == true,
                            "Window button \(kind) lost its click at \(size)")
            }
            let brand = mark.union(name)
            let gap = brand.minY - buttonsBottom
            try require(gap >= 10 && search.minY >= brand.maxY,
                        "Sidebar gap \(gap)pt at \(size) · buttons end at \(buttonsBottom)pt · mark \(mark), name \(name), search \(search)")
            try require(handle(search.midX, buttonsBottom / 2) && handle(mark.midX, buttonsBottom + gap / 2) &&
                        handle(mark.midX, mark.midY) && handle(name.midX, name.midY) && handle(search.midX, search.minY - 2),
                        "Sidebar title strip or brand does not drag at \(size)")
            print("PASS Traffic lights · \(size) · bottom \(buttonsBottom)pt · mark \(mark.minY)pt · name \(name.minY)pt · gap \(gap)pt")
        }
        try require(handle(225, 24) && handle(280, 23) && handle(774, 24) && handle(1166, 25),
                    "Right margin, page title or empty strip does not drag")
        let range = try Capture.center(window, "30 天")
        let filter = try Capture.center(window, "token-filters")
        try require(!handle(range.x, range.y) && !handle(filter.x, filter.y), "Drag area covers header controls")
        try await Capture.click(window, "30 天")
        try await Capture.click(window, "token-filters")
        try require(model.token.range == 2 && model.token.filtersOpen, "Controls lost clicks behind the title bar")
        model.token.reset()
        print("PASS WindowHandle · both edges and static titles drag, range and filter buttons receive clicks")
    }

    func testViews() throws {
        let model = Scenes.make()
        let token = model.token
        guard let report = token.report, let book = token.book else { throw Problem("No synthetic ledger") }
        guard let trend = report.todayForecast else { throw Problem("Missing today's projection") }
        try require(Int(trend.cutoffHour) == book.stamp / 3600 % 24 && trend.todayActual == report.total.tokens &&
                    trend.cumulative.last?.predicted == Double(report.total.tokens + report.left), "Cumulative and forecast totals")
        try require(Metric.money(10, fx: nil) == "$10.00" && Metric.money(10, fx: 7.2) == "¥72.00", "Explicit exchange rate")
        token.range = 1
        try require(token.report?.days.count == 7, "Seven days")
        token.range = 2
        try require(token.report?.days.count == 30 && token.report?.periods.count == 30, "Thirty calendar days")
        let active = (1...99).map { UInt64($0) * 30_000_000 } + [11_300_000_000]
        let heat = HeatScale(Array(repeating: 0, count: 250) + active.map { Double($0) })
        let levels = [0, 750_000_000, 1_500_000_000, 2_400_000_000, 11_300_000_000].map { ActivityMap.colors[heat.level(Double($0))] }
        try require(levels.first == Theme.heat.first && levels.last == Theme.heat.last &&
                    zip(levels, levels.dropFirst()).allSatisfy { $0 != $1 }, "Active-day heat levels collapsed")
        token.client = "codex"
        token.model = "gpt-6.3-astra"
        try require(token.report?.clients.count == 1 && token.report?.models.count == 1, "Client and model filters")
        token.reset()
        try require(token.report?.total.tokens == report.total.tokens && token.report?.milestones.isEmpty == false, "Reset")
        let accounts = model.accounts
        try require(accounts.cards.first?.quota?.windows.map(\.seconds) == [18000, 604800] &&
                    accounts.cards.last?.quota?.windows.map(\.seconds) == [604800],
                    "Missing quota was filled in")
        let sparseAccounts = Scenes.sparseAccounts()
        let pool = AccountPool(cards: Array(sparseAccounts.saved.prefix(3)), now: Scenes.now)
        try require(pool.members == 1 && pool.windows.count == 1 && pool.windows.first?.title == "7d" &&
                    pool.windows.first?.remaining == 100, "Missing windows lowered the pool mean")
        let expiredPool = AccountPool(cards: Array(sparseAccounts.saved.prefix(3)), now: Scenes.now.addingTimeInterval(3 * 86400))
        try require(expiredPool.members == 0 && expiredPool.windows.isEmpty, "Expired quota in pool")
        let full = AccountPool(cards: accounts.cards, now: Scenes.now)
        try require(full.members == 5 && full.windows.map(\.count) == [4, 5] &&
                    full.windows.map(\.remaining) == [73, 58.2], "Window-specific means")
        accounts.list.saved[1].quota = Quota([UsageWindow(10800, remaining: 45)])
        try require(accounts.cards[1].summary.windows.map(\.title) == ["3h"], "Account windows should follow the service")
        let pipeline = model.delivery
        try require(pipeline.decision?.id == "work-0" && pipeline.decision?.sources.count == 2 &&
                    pipeline.decision?.steps.map(\.outcome) == [.done, .done, .rejected, .done, .waiting],
                    "Decision track lost a handoff")
        pipeline.tab = .history
        pipeline.query = "交班流程建议"
        try require(pipeline.history.map(\.id) == ["work-4"], "Non-code deliverable not found")
        try require(Page.allCases == [.token, .accounts, .pipeline, .memory], "Four top-level pages")
        let memory = model.memory
        try require(!memory.live && memory.current?.name == "ChatGPT" && memory.current?.canQuit == true &&
                    memory.apps.filter { $0.background || $0.bundleID == "com.apple.finder" }.allSatisfy { !$0.canQuit },
                    "Show enabled sample actions while protecting Finder and background processes")
        print("PASS Views · filtered ledger, forecast, exchange rate, quota windows, history, memory")

        var data = Scenes.panel(Scenes.make())
        data.tasks = Array(data.tasks.prefix(2))
        let panel = StatusPanel(data)
        let window = MenuWindow(panel)
        defer { window.close() }
        var actions = [PanelAction]()
        panel.activate = { actions.append($0) }
        let layout = panel.layoutInfo
        for point in [NSPoint(x: 372, y: 23), NSPoint(x: 405, y: 23), NSPoint(x: 380, y: layout.accountRows[1].minY + 16),
                      NSPoint(x: 100, y: layout.pipeline.minY + layout.tasks[0].frame.midY),
                      NSPoint(x: 214, y: layout.memory.midY)] {
            let target = panel.subviews.compactMap { $0 as? NSButton }.first { $0.frame.contains(point) }
            target?.performClick(nil)
        }
        _ = panel.performKeyEquivalent(with: key("o", code: 31, cmd: true, window))
        _ = panel.performKeyEquivalent(with: key("k", code: 40, cmd: true, window))
        try require(actions == [.refresh, .open(.token), .account("standby"), .task("work-0"), .open(.memory), .open(.token), .commands], "Menu action mapping")
        try require(!window.styleMask.contains(.titled) && !window.hasShadow && panel.bounds.size == panel.preferredSize &&
                    layout.size == CGSize(width: 432, height: 654) && data.tasks.first?.state == .needsYou &&
                    PanelLayout.titleWidth == 222 && (21...36).contains(layout.tasks[0].textHeight) &&
                    layout.tasks.allSatisfy { $0.font.pointSize == 12.5 } && layout.tasks[0].style.lineBreakMode == .byWordWrapping &&
                    layout.tasks[0].frame.maxY == layout.tasks[1].frame.minY,
                    "Long check-in must occupy two complete lines: \(layout.size), \(layout.tasks.map(\.textHeight))")
        var update = WorkUpdate()
        update.note = "正在部署。"
        data.tasks[1] = try update.event(after: [data.tasks[1]], at: Scenes.now)
        panel.content = data
        window.fit()
        try require(panel.bounds.size == CGSize(width: 432, height: 638), "One short title and one long title")
        update.note = data.tasks[0].headline
        data.tasks[1] = try update.event(after: [data.tasks[1]], at: Scenes.now)
        panel.content = data
        window.fit()
        try require(panel.bounds.size == CGSize(width: 432, height: 654) &&
                    panel.layoutInfo.tasks[1].frame.maxY <= panel.layoutInfo.pipeline.height, "Two long titles")
        let sparse = Scenes.sparseAccounts()
        data.accounts = sparse.saved.prefix(2).map(\.summary)
        panel.content = data
        window.fit()
        let rows = panel.layoutInfo.accountRows
        try require(rows.map(\.height) == [48, 54] && rows[0].maxY == rows[1].minY &&
                    data.quotaSummary(data.accounts[0]) == "额度待刷新" &&
                    data.quotaSummary(data.accounts[1]).hasPrefix("7d 剩余 100%") &&
                    !data.quotaSummary(data.accounts[1]).contains("5h"), "Sparse quota layout")
        panel.highlight(NSPoint(x: 388, y: rows[1].minY + 10))
        try require(panel.hovered == .account("standby"), "Sparse quota hit target moved")
        data.now = data.now.addingTimeInterval(3 * 86400)
        panel.content = data
        window.fit()
        try require(panel.layoutInfo.accountRows.map(\.height) == [48, 48], "Expired quota left a slot")
        panel.content = PanelContent()
        window.fit()
        try require(panel.bounds.size == CGSize(width: 432, height: 400) &&
                    panel.layoutInfo.footer.maxY == panel.bounds.height, "Empty menu")
        print("PASS Menu · actual buttons and shortcuts, 432 × 400/638/654pt, two-line check-ins, sparse and expired quotas")
    }
}
