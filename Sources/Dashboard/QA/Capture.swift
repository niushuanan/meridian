import SwiftUI
import MenuPanel
import Instrument
import WorkbenchCore

@MainActor enum Capture {
    static let wide = CGSize(width: 1280, height: 800)
    static func run(_ directory: URL) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let model = Scenes.make()
        let controller = DashboardWindow(model)
        controller.show(activate: false)
        controller.window.makeKey()
        isolatePointer(in: controller.window)
        defer { controller.window.close() }
        func shot(_ file: String) async throws {
            try await settle(controller.window)
            guard let frame = controller.host.superview else { throw Problem("主窗尚未附着") }
            try save(frame, directory, file)
        }
        let window = controller.window
        window.setContentSize(wide)
        try await shot("01-token-monitor")
        window.setContentSize(DashboardWindow.standard)
        try await settle(window)
        try await click(window, "token-filters")
        try require(model.token.filtersOpen, "筛选未展开")
        try await shot("01i-token-filters")
        try await dropdown(controller, at: "token-client", name: "01d-dropdown-client-open", directory)
        try await dropdown(controller, at: "token-model", name: "01e-dropdown-model-open", directory)
        try await dropdown(controller, at: "token-vendor", name: "01f-dropdown-vendor-open", directory)
        try await click(window, "CNY")
        try await shot("01h-cny-input")
        try require(window.firstResponder is NSTextView, "汇率输入框未取得焦点")
        try await click(window, "USD")
        model.token.chooseClient("codex")
        try await click(window, "token-filters")
        try await shot("01k-token-applied")
        model.token.clearFilters()
        model.token.position.scrollTo(edge: .bottom)
        try await settle(window)
        try await click(window, "用量结构与帕累托")
        try require(model.token.openInsights == ["growth", "structure"], "洞察卡未独立展开")
        model.token.position.scrollTo(id: "lenses", anchor: .top)
        try await shot("01j-token-analysis")
        try await insights(model.token, window, shot)
        try await analysis(model.token, window, shot)
        model.navigate(.accounts)
        try await shot("02-codex-accounts")
        try await click(window, "卡片")
        try require(model.accounts.layout == 1, "账号卡片未展开")
        var unsaved = model.accounts.list.saved.removeFirst()
        unsaved.saved = false
        model.accounts.list.current = unsaved
        try await shot("02a-account-cards")
        try await relays(model.accounts, window, shot)
        try await click(window, "列表")
        model.accounts.hovered = "standby"
        try await shot("02e-account-hover")
        try await dropdown(controller, at: "more-standby", name: "02d-account-more", directory, width: 248)
        model.accounts.hovered = nil
        try await dropdown(controller, at: "switch-policy", name: "02c-account-policy", directory)
        model.accounts.policy = .later
        model.handle(Message(.account, .accounts, id: "standby"))
        try await shot("02b-account-confirm")
        model.accounts.prompt = nil
        model.accounts.list = Scenes.sparseAccounts()
        try await shot("02f-account-sparse")
        var sparse = Scenes.panel(model)
        sparse.accounts = Array(sparse.accounts.prefix(2))
        try await menu(sparse, directory, "05b-menubar-sparse")
        model.accounts.list = Scenes.accounts()
        let samples = directory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: samples) }
        try await pipeline(model, controller, directory, samples, shot)
        model.navigate(.memory)
        try await shot("04-memory-board")
        model.memory.table = 1
        model.memory.sort(.name)
        try await shot("04b-memory-apps")
        model.memory.table = 0
        model.memory.sort(.bytes)
        model.navigate(.token)
        Scenes.answer(model)
        try await shot("06-cmdk-focused-ai")
        window.setContentSize(wide)
        try await shot("v8-command-wide")
        window.setContentSize(DashboardWindow.compact)
        try await shot("v8-command-compact")
        try require(controller.window.firstResponder is NSTextView, "命令栏未获得输入焦点")
        model.commands.close()
        try await menu(Scenes.panel(model), directory, "05-menubar-popover")
        model.navigate(.token)
        try await shot("07-compact-960x640")
        model.token.filtersOpen = true
        try await shot("07j-compact-filters")
        model.token.filtersOpen = false
        model.accounts.policy = .confirm
        model.navigate(.accounts)
        try await shot("07b-compact-accounts")
        try await compactPipeline(model, window, shot)
        model.navigate(.memory)
        try await shot("07d-compact-memory")
        model.delivery.tab = .history
        model.navigate(.pipeline)
        try await shot("07e-compact-history")
        model.navigate(.token)
        model.token.range = 2
        model.token.openInsights = ["growth"]
        try await settle(controller.window)
        model.token.position.scrollTo(id: "lenses", anchor: .top)
        try await shot("07g-compact-lenses")
        model.token.openInsights = []
        model.token.detailsExpanded = true
        try await settle(window)
        model.token.position.scrollTo(id: "ranking", anchor: .top)
        try await shot("07h-compact-details")
        try await agent(directory)
    }

    static func insights(_ state: TokenState, _ window: NSWindow, _ shot: (String) async throws -> Void) async throws {
        state.range = 2
        state.openInsights = ["growth"]
        try await settle(window)
        state.position.scrollTo(edge: .bottom)
        try await settle(window)
        let previous = NSWorkspace.shared.frontmostApplication
        defer {
            window.orderBack(nil)
            isolatePointer(in: window)
            if NSApp.isActive { previous?.activate() }
        }
        let count = CGFloat(state.report!.journey.count - 1)
        try await drag(window, chart: "growth", to: (count + 18) / (count + 30))
        try await shot("01q-token-modular-forecast")
        try require(frame(window, "anchor-growth") != nil && frame(window, "readout-forecast") != nil, "预测读数未出现")
        state.range = 0
        state.compositionMode = .tokenTypes
        state.openInsights = ["structure", "cost", "lifecycle"]
        try await settle(window)
        state.position.scrollTo(id: "lenses", anchor: .top)
        try await shot("01r-token-module-expanded")
    }

    static func relays(_ state: AccountState, _ window: NSWindow, _ shot: (String) async throws -> Void) async throws {
        state.list = Scenes.relayAccounts(active: true)
        state.hovered = "standby"
        state.updatePolicy {
            $0.autoSwitchOnLimit = true; $0.fallbackToRelay = true
            $0.accountQuotaFloors = ["main": 20, "lab": 30]
        }
        try await shot("02g-accounts-cards-relay")
        state.hovered = nil
        state.list = Scenes.relayAccounts()
        try await settle(window)
        try await click(window, "remove-relay-limix")
        try await shot("02l-accounts-card-remove-confirm")
        try await click(window, "cancel-relay-removal")
        state.list = Scenes.relayAccounts(proxy: true)
        try await click(window, "列表")
        let relayButton = frame(window, "relay-limix")
        try await click(window, "relay-limix")
        try require(state.relayPrompt?.id == "limix" && frame(window, "relay-switch-dialog") != nil && frame(window, "relay-limix") == relayButton, "未进入居中中转站确认或底表发生位移")
        try await shot("02h-accounts-list-relay-confirm"); try await click(window, "cancel-relay-switch")
        window.setContentSize(DashboardWindow.compact)
        try await shot("02i-accounts-compact")
        state.updatePolicy { $0.switchThresholdPercent = 15 }
        try await shot("02p-auto-switch-compact")
        try await click(window, "auto-switch")
        try await shot("02q-auto-panel-compact")
        window.setContentSize(wide)
        state.list.saved.removeLast()
        state.updatePolicy { $0.switchThresholdPercent = 10 }
        try await shot("02m-auto-switch-wide")
        try await click(window, "auto-switch")
        try await shot("02n-auto-panel-wide")
        try await click(window, "自动切号")
        try await shot("02o-auto-off-wide")
        window.setContentSize(DashboardWindow.standard)
        state.updatePolicy { $0.autoSwitchOnLimit = true }
        state.list = Scenes.relayAccounts(proxy: true, active: true)
        state.list.saved.removeLast()
        try await shot("02k-accounts-list-relay")
        let original = frame(window, "remove-relay-ali")
        try await click(window, "remove-relay-ali")
        try require(state.relayRemovePrompt?.id == "ali" && frame(window, "relay-removal-dialog") != nil &&
                    frame(window, "remove-relay-ali") == original, "移除弹窗未显示或底表位置发生变化")
        try await shot("02j-accounts-relay-remove-confirm")
        try await click(window, "cancel-relay-removal")
        state.list = Scenes.accounts()
        state.updatePolicy { $0 = SwitchSettings() }
        try await settle(window)
    }

    private static func analysis(_ state: TokenState, _ window: NSWindow,
                                 _ shot: (String) async throws -> Void) async throws {
        state.reset()
        state.forecastView = 1
        try await shot("01l-forecast-3h")
        state.hourly = true
        try await shot("01g-forecast-hourly")
        try await click(window, "7 天")
        try await click(window, "累计走势")
        try require(state.range == 1 && state.forecastView == 2, "未切到 7 天累计走势")
        try await shot("01n-cumulative-7d")
        state.fx = 7.2
        try await click(window, "API 等价成本")
        try require(state.metric == .cost && state.forecastView == 2, "等价费用没有切到 7 天累计")
        try await shot("01c-cumulative-cny")
        state.fx = nil
        state.selectMetric(.total)
        try await click(window, "30 天")
        try require(state.range == 2 && state.forecastView == 2, "未切到 30 天累计走势")
        try await shot("01o-cumulative-30d")
        try await click(window, "全部")
        try require(state.range == 3 && state.forecastView == 2, "未切到全部累计走势")
        try await shot("01p-cumulative-all")
        state.reset()
        state.range = 2
        state.forecastView = 3
        try await settle(window)
        try await shot("08a-rhythm-usage")
        state.rhythmMode = .platforms
        try await shot("08-rhythm-platforms")
        state.rhythmMode = .cache
        try await shot("08b-rhythm-cache")
        state.rhythmMode = .calls
        try await shot("08c-rhythm-calls")
        state.forecastView = 0
        state.detailTab = 1
        try await shot("01m-client-table")
        state.detailTab = 2
        try await settle(window)
        state.position.scrollTo(id: "ranking", anchor: .top)
        try await shot("09d-ranking-day")
        state.rankPage = 1
        state.selectedRank = state.ranking?.rows.first?.id
        try await shot("09-ranking-drill")
        state.range = 3
        state.grain = 1
        state.rankMode = .week
        state.selectedRank = state.ranking?.podium.first?.id
        try await shot("09b-ranking-week")
        state.grain = 2
        state.rankMode = .month
        try await shot("09c-ranking-month")
        state.grain = 0
        state.rankMode = .day
        state.detailTab = 3
        state.position.scrollTo(edge: .top)
        try await shot("10h-heatmap-tokens")
        state.heatMetric = .cost
        try await shot("10e-heatmap-cost")
        func lens(_ index: Int, _ name: String) async throws {
            state.openInsights = [["structure", "structure", "cost", "growth", "lifecycle", "lifecycle"][index]]
            state.structureTab = index == 1 ? 1 : 0
            state.lifecycleTab = index == 5 ? 1 : 0
            try await settle(window)
            state.position.scrollTo(id: "lenses", anchor: .top)
            try await shot(name)
        }
        try await lens(3, "01b-token-history")
        state.compositionMode = .vendors
        try await lens(0, "10-vendors-cost")
        state.growthMetric = .cost
        try await lens(3, "10i-cumulative-cost")
        state.compositionMode = .tokenTypes
        try await lens(0, "10b-types-calls")
        state.growthMetric = .calls
        try await lens(3, "10j-cumulative-calls")
        try await lens(1, "10c-pareto-output")
        state.growthMetric = .output
        try await lens(3, "10k-cumulative-output")
        try await lens(2, "10d-costs-heatmap")
        state.range = 2
        try await lens(4, "10f-platform-migration")
        try await lens(5, "10g-model-lifecycle")
        state.openInsights = []
        state.detailTab = 0
        state.detailsExpanded = true
        try await settle(window)
        state.position.scrollTo(id: "ranking", anchor: .top)
        try await shot("11-model-summary")
        state.range = 3
        state.detailMode = .monthly
        state.detailMetric = .calls
        try await shot("11b-model-monthly")
        state.detailMode = .daily
        state.detailMetric = .cost
        state.fx = 7.2
        try await shot("11c-model-daily")
        state.fx = nil
        state.reset()
    }

    private static func menu(_ data: PanelContent, _ directory: URL, _ name: String) async throws {
        let panel = StatusPanel(data)
        let window = MenuWindow(panel)
        window.level = .normal
        window.ignoresMouseEvents = true
        window.orderBack(nil)
        defer { window.close() }
        panel.highlight(CGPoint(x: -1, y: -1))
        try await settle(window)
        try save(panel, directory, name)
    }

    static func dropdown(_ controller: DashboardWindow, at key: String,
                                 name: String, _ directory: URL, width: CGFloat = 320) async throws {
        let main = controller.window
        try await click(main, key)
        guard let popup = SelectSurface.current(in: main), let frame = controller.host.superview else {
            throw Problem("\(name) 没有弹出下拉选项")
        }
        let rect = popup.optionsRect
        try require(rect.width == width && rect.height > 30 && rect.height <= 280 && frame.bounds.contains(rect),
                    "\(name) 下拉边界不符 \(rect)")
        try save(frame, directory, name)
        try await click(main, x: 63, y: 168)
        try require(SelectSurface.current(in: main) == nil, "\(name) 下拉未关闭")
    }

    static func save(_ view: NSView, _ directory: URL, _ name: String) throws {
        let size = view.bounds.size
        let compact = name.hasPrefix("07") || name.hasSuffix("-compact")
        let expected = view.window is AgentHudPanel ? AgentHudPanel.stage : (view as? StatusPanel)?.preferredSize ??
            (compact ? DashboardWindow.compact : (name.hasSuffix("-wide") || name == "01-token-monitor") ? wide : DashboardWindow.standard)
        try require(size == expected, "\(name) 实际尺寸 \(size)，预期 \(expected)")
        let rep = try raster(view)
        guard let data = rep.representation(using: .png, properties: [:]) else { throw Problem("无法保存 \(name)") }
        let url = directory.appending(path: name + ".png")
        try data.write(to: url, options: .atomic)
        guard let image = NSBitmapImageRep(data: try Data(contentsOf: url)),
              image.pixelsWide == Int(size.width * 2), image.pixelsHigh == Int(size.height * 2) else {
            throw Problem("\(name) 未能以 2× 输出")
        }
        print("\(name).png \(image.pixelsWide) × \(image.pixelsHigh)")
    }
    static func raster(_ view: NSView) throws -> NSBitmapImageRep {
        let size = view.bounds.size
        let w = Int(size.width) * 2, h = Int(size.height) * 2
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 32) else { throw Problem("无法分配截图缓冲区") }
        if let bitmap = rep.bitmapData { memset(bitmap, 0, rep.bytesPerRow * h) }
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }
}
