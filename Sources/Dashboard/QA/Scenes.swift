import Foundation
import Instrument
#if !RELEASE_BUNDLE
import MenuPanel
#endif
import WorkbenchCore

@MainActor enum Scenes {
    // 2026-12-25 11:42 in Shanghai. No live feed, store, settings, or service is constructed.
    static let now = Date(timeIntervalSince1970: 1_798_170_120)
    static let primary = HarnessModel.neon

    static let legacyConfig: WorkbenchConfig = {
        var config = WorkbenchConfig()
        config.workflow = .v8
        config.home = "token"
        config.onboardingDismissed = true
        config.agents = WorkClient.builtins
        config.runtime.providers = [ConfigDetect.agy]
        config.runtime.defaultProvider = ConfigDetect.agy.id
        config.routing.defaultAgentID = WorkClient.antigravity.rawValue
        config.routing.presets = try! RouterPresetStore(root: nil).load()
        config.routing.contextSources = config.routeAgents.map(\.id)
        config.projects = [.init(id: "limix", name: "Limix"),
                           .init(id: "meridian", name: "Meridian", aliases: ["big-brother"])]
        config.monitor.enabled = true
        config.monitor.timeZone = BoardSample.schedule.timeZone
        config.monitor.defaultWorkspace = "Limix"
        config.monitor.dispatchAgentID = WorkClient.antigravity.rawValue
        config.monitor.targets = BoardSample.environments.enumerated().map { .init(id: "target-\($0.offset)", name: $0.element) }
        config.monitor.schedule = .init(hour: BoardSample.schedule.hour, minute: BoardSample.schedule.minute,
                                        timeZone: BoardSample.schedule.timeZone)
        config.collaboration.mode = .loop
        config.collaboration.defaultLoopID = BoardCollabMode.agCodex.rawValue
        let first = CollabStep(id: "plan", agentID: "antigravity", stageID: "code", action: "统筹方案")
        config.collaboration.loops = [
            .init(id: BoardCollabMode.agCodex.rawValue, name: "AG + Codex 规范研发流", steps: [
                first, .init(id: "build", agentID: "codex", stageID: "code", action: "开发和自检")
            ]),
            .init(id: BoardCollabMode.agSolo.rawValue, name: "Antigravity 独立执行", steps: [first])
        ]
        return config
    }()

    static func make(config: WorkbenchConfig = legacyConfig, actions: ConversationActions? = nil) -> Workspace {
        // Legacy decoders and menu artwork also consult the process presentation snapshot.
        WorkbenchConfig.present(config)
        let model = Workspace(profile: nil, root: nil, now: now, actions: actions)
        model.config.save { $0 = config }
        model.delivery.configure(config)
        model.board.workspace = model
        model.board.configure(config)
        model.agent.workspace = model
        model.agent.configure(config)
        model.navigate(Page.fromConfigID(config.home) ?? .pipeline)
        model.token.install(ledger())
        model.accounts.list = accounts()
        model.delivery.data = config.workflow == .v8 ? factory() : dynamicFactory(config)
        model.board.snapshot = BoardSample.snapshot(now: now, latest: model.delivery.data.tasks.map(\.latest))
        model.board.selectedDay = model.board.snapshot.today
        model.board.snapshot.configuredEnvironments = config.monitor.environments
        if config.monitor.schedule == legacyConfig.monitor.schedule { model.board.schedule = BoardSample.schedule }
        if model.board.snapshot.shouldShowWelcome { model.board.showBrief() }
        model.delivery.installed = model.delivery.skillAgents.map(\.client)
        model.delivery.visible = Capture.needsControlFrames
        model.commands.connect(to: config.runtime.provider(for: .interactive))
        model.commands.options = [primary, HarnessModel(id: "gemini-helium", provider: "Gemini", model: "Gemini Helium")]
        model.commands.ready = true
        model.memory.snapshot = memory()
        return model
    }

    private static func memory() -> MemorySample {
        let apps: [(String, String, String, Double, Int)] = [
            ("ChatGPT", "/Applications/ChatGPT Classic.app", "com.openai.chat", 3.2, 9),
            ("Google Chrome", "/Applications/Google Chrome.app", "com.google.Chrome", 2.4, 14),
            ("系统与后台", "background", "", 2.1, 18),
            ("飞书", "/Applications/Lark.app", "com.electron.lark", 1.4, 12),
            ("微信", "/Applications/WeChat.app", "com.tencent.xinWeChat", 1.1, 9),
            ("Antigravity", "/Applications/Antigravity.app", "com.google.antigravity", 0.86, 7),
            ("终端", "/System/Applications/Utilities/Terminal.app", "com.apple.Terminal", 0.42, 6),
            ("访达", "/System/Library/CoreServices/Finder.app", "com.apple.finder", 0.31, 2)
        ]
        let system = PhysicalMemory(total: 17_179_869_184, page: 16384, internalPages: 466_200,
            purgeable: 14_000, wiredPages: 144_200, compressedPages: 176_900, externalPages: 169_000,
            swapUsed: 1_181_116_006, swapTotal: 2_147_483_648, pressure: 1)
        let groups = apps.enumerated().map { i, app in
            let pid = Int32(2851 + i * 135)
            var processes = [MemoryProcess]()
            var remaining = UInt64(app.3 * 1_073_741_824)
            for j in 0..<app.4 {
                let part = j + 1 == app.4 ? remaining : remaining * (j == 0 ? 41 : 28) / 100
                let suffix = ["", " Helper (Renderer)", " Helper (GPU)", " Helper (Plugin)"][min(j, 3)]
                processes.append(MemoryProcess(pid + Int32(j), app.0 + suffix, part))
                remaining -= part
            }
            return ApplicationUsage(name: app.0, path: app.1, bundleID: app.2, pid: pid, processes: processes,
                                    canQuit: app.2 == "com.openai.chat")
        }
        return MemorySample(system: system, apps: groups)
    }

    private static func ledger() -> LedgerAnalytics {
        let clients = ["codex", "dsh", "zcode", "antigravity-extension", "workbuddy", "claude", "opencode", "antigravity-cli"]
        let models = ["gpt-6.3-astra", "glm-5.4", "DeepSeek-V4-Pro", "gemini-4-hydrogen-tiered-high", "Kimi K3.1",
                      "claude-sonnet-4.6", "qwen3.6-plus", "gemini-4-neon", "grok-4"]
        let shares = [0.673, 0.182, 0.095, 0.024, 0.014, 0.007, 0.002, 0.002, 0.001]
        let weights = [23, 17, 15, 14, 12, 14, 23, 42, 74, 85, 88, 84, 86, 93, 102, 108, 103, 91, 79, 70, 58, 46, 33, 23]
        let caches = [0.986, 0.974, 0.94, 0.912, 0.81, 0.755, 0.918, 0.877, 0.941]
        let perCall = [146_000.0, 161_000, 117_400, 153_000, 82_000, 67_900, 54_000, 141_700, 80_000]
        let history = 350
        var samples = [(day: Int, client: String, model: String, hours: [Amount])]()
        let unit = 1_340_000_000 / Double(weights.prefix(12).reduce(0, +))
        for day in 0..<history {
            let today = day == history - 1
            let weekday = [0.91, 0.88, 1.04, 0.98, 0.93, 0.60, 0.55][day % 7]
            let season = weekday * (0.3 + 0.7 * Double(day) / Double(history)) * (1 + 0.14 * sin(Double(day) * 0.22))
            let scale = today ? 1 : season
            // Preserve each daily total while shifting traffic between the two principal clients.
            var mix = shares
            if !today {
                let transfer = 0.16 + 0.15 * sin(Double(day) * 0.28) + (day % 9 == 0 ? 0.14 : 0)
                mix[0] -= transfer
                mix[1] += transfer
            }
            for i in models.indices {
                var hours = [Amount]()
                for hour in weights.indices {
                    var amount = Amount()
                    if !today || hour <= 11 {
                        let rhythm = hour >= 18 && !today ? 0.86 : 1.0
                        let n = UInt64(Double(weights[hour]) * unit * mix[i] * scale * rhythm)
                        // The sample includes both long-context reuse today and earlier generation-heavy days.
                        let reuse = today ? caches[i] : caches[i] * (0.71 + 0.11 * sin(Double(day) * 0.5))
                        let cached = UInt64(Double(n) * reuse)
                        let output = (n - cached) / (today ? 9 : 3)
                        // Synthetic four-way pricing reproduces the design example using the same
                        // arithmetic as the cards, including a small non-zero cache-write share.
                        let written = cached / 267, read = cached - written
                        amount.usage = Usage(n - cached - output, output, read, written)
                        amount.calls = UInt64((Double(n) / perCall[i]).rounded())
                        amount.usd = SIMD4(Double(amount.usage.input) * 5, Double(output) * 25,
                                           Double(read) * 0.30, Double(written) * 6.25) / 1e6
                        amount.savings = Double(read) * 4.70 / 1e6
                    }
                    hours.append(amount)
                }
                samples.append((day, clients[i % clients.count], models[i], hours))
            }
        }
        func hours(_ day: Int) -> [UInt64] {
            let list = samples.filter { $0.day == day }
            return (0..<24).map { h in list.reduce(UInt64(0)) { $0 + $1.hours[h].tokens } }
        }
        let recent = (1...7).map { hours(history - $0 - 1) }
        let prediction = sampleForecast(hours(history - 1), recent)
        return LedgerAnalytics(at: now, days: history, clients: clients, samples: samples, forecast: prediction)
    }

    // Exercise DSH's wire format. Both comparison curves come from the sample ledger.
    static func sampleForecast(_ actual: [UInt64], _ recent: [[UInt64]], remainingMillions: Int = 1870) -> Forecast {
        let rhythm = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 38, 149, 153, 157, 172, 180, 177, 165, 161, 148, 138, 129, 103]
        let scale = Double(remainingMillions) / Double(rhythm.reduce(0, +))
        let week = (0..<24).map { h in Double(recent.reduce(UInt64(0)) { $0 + $1[h] }) / 7 }
        let used = actual.reduce(0, +), left = remainingMillions * 1_000_000
        let total = used + UInt64(left)
        let hours: [[String: Any]] = actual.indices.map { i in
            ["hour": i, "actual": actual[i], "remaining": Double(rhythm[i]) * scale * 1_000_000]
        }
        let reference: [String: Any] = [
            "yesterday": ["available": true, "date": "2026-12-24", "hours": recent[0]] as [String: Any],
            "week": ["days": 7, "hours": week] as [String: Any]
        ]
        let all: [String: Any] = ["actual": used, "remaining": left, "total": total, "hours": hours,
                                  "comparisons": reference, "lower": total - 340_000_000, "upper": total + 330_000_000]
        let fixture: [String: Any] = ["forecasts": ["all": all], "cutoffHour": 11.7, "date": "2026-12-25",
                                     "generatedAt": Int(now.timeIntervalSince1970 * 1000), "model": "sample"]
        return try! JSONDecoder().decode(Forecast.self, from: JSONSerialization.data(withJSONObject: fixture))
    }

    static func accounts() -> Accounts {
        var list = Accounts()
        func card(_ id: String, _ email: String, _ plan: String, _ room: String,
                  _ short: Double?, _ week: Double, _ minutes: Double, _ days: Double) -> LoginCard {
            var windows = [UsageWindow(604800, remaining: week, reset: now.addingTimeInterval(days * 86400))]
            if let short {
                windows.insert(UsageWindow(18000, remaining: short, reset: now.addingTimeInterval(minutes * 60)), at: 0)
            }
            return LoginCard(id: id, email: email + "@example.com", plan: plan, workspace: room,
                             current: id == "main", saved: true, quota: Quota(windows, updated: now))
        }
        list.saved = [card("main", "studio", "Pro", "个人工作区", 82, 39, 134, 2.8),
                      card("standby", "backup.studio", "Pro", "备用主号", 100, 74, 276, 3.6),
                      card("lab", "team.lab", "Team", "团队工作区", 14, 28, 48, 1.1),
                      card("research", "research.hk", "Plus", "调研备用号", 96, 88, 290, 5.2),
                      card("editor", "editor", "Pro", "文档工作区", nil, 62, 0, 4.5)]
        list.current = list.saved.first
        list.lastBackup = now.addingTimeInterval(-16440)
        return list
    }

    static func relayAccounts(proxy: Bool = false, active: Bool = false) -> Accounts {
        var list = accounts()
        list.saved.remove(at: 3)
        list.relays = [
            RelayCard(id: "limix", name: "Limix", host: "api.example.com", model: "gpt-6.3-astra",
                      models: ["gpt-6.3-astra", "gpt-6.2-astra", "gpt-6.1-sol", "gpt-6", "glm-5.4"],
                      notes: "Limix 中转 GPT6"),
            RelayCard(id: "star", name: "星巢", host: "relay.example.com", model: "gpt-6.1-sol",
                      models: ["gpt-6.1-sol", "claude-sonnet", "gpt-6", "glm-5.4", "gpt-5.6-sol", "kimi"],
                      notes: "六模型备用")
        ]
        if proxy {
            list.relays.append(RelayCard(id: "ali", name: "阿里", host: "proxy.example.com", model: "gpt-5.6-sol",
                                         models: ["gpt-5.6-sol", "glm-5.4", "kimi"], needsProxy: true))
        }
        if active {
            list.activeRelayID = "limix"
            list.activeRelayHost = list.relays.first?.host
            list.saved[0].current = false
            list.current = list.saved[0]
        }
        return list
    }

    static func sparseAccounts() -> Accounts {
        var list = accounts()
        list.saved[0].quota = nil
        list.current = list.saved[0]
        list.saved[1].quota = Quota([UsageWindow(604800, remaining: 100, reset: now.addingTimeInterval(2 * 86400))],
                                    updated: now)
        list.saved[2].quota = nil
        return list
    }

    #if !RELEASE_BUNDLE
    static func answer(_ model: Workspace) {
        model.showCommands()
        let state = model.commands
        state.query = "今天用量涨得快吗？现在该切哪个 Codex 账号？"
        state.issue = ""
        state.ready = true
        state.steps = [HarnessCall("use", "meridian_token_stats", status: "completed"),
                       HarnessCall("quota", "meridian_accounts_status", status: "completed"),
                       HarnessCall("queue", "meridian_work_list", status: "completed")]
        guard let report = model.token.daily else { return }
        let expected = Double(report.total.tokens + report.left)
        let mean = report.journey.dropLast().suffix(7).reduce(0.0) { $0 + Double($1.sum.tokens) } / 7
        let change = expected / mean - 1
        let trend = change >= 0 ? "高" : "低"
        let comparison = abs(change) < 0.01 ? "与过去 7 天日均基本持平" :
            "比过去 7 天日均\(trend) " + Display.percent(abs(change) * 100)
        let answer = "今天预计处理 \(Display.count(expected, unit: model.token.unit)) Token，\(comparison)。\n" +
            "当前账号的 7 天额度还剩 39%，备用主号还剩 74%。长任务建议用备用主号。"
        state.answer = answer
        state.recommendation = "account:standby"
    }

    static func panel(_ model: Workspace) -> PanelContent {
        var panel = PanelContent()
        panel.unit = model.token.unit
        panel.footprint = 26
        panel.memory = model.memory.snapshot?.system
        panel.now = now
        if let report = model.token.daily {
            panel.pulse.isReady = true
            panel.pulse.today = report.total.tokens
            panel.pulse.cached = report.total.usage.cache + report.total.usage.write
            panel.pulse.hours = report.hourly.map(\.sum.tokens)
            panel.remaining = report.remaining
            panel.pulse.todayForecast = report.todayForecast
            panel.cost = report.total.cost
        }
        panel.accounts = model.accounts.cards.map {
            var account = $0.summary
            account.title = $0.email
            return account
        }
        panel.tasks = model.delivery.data.tasks.filter { $0.state != .done }.map(\.latest)
        return panel
    }
    #endif
}
