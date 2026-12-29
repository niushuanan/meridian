import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore
@testable import MenuPanel

extension InterfaceChecks {
    func testAnalysisState() async throws {
        let state = Scenes.make().token
        try checkCumulative(state)
        try checkProjection(state)
        try require(state.openInsights == ["growth"], "Default independent cards")
        for key in ["structure", "cost", "lifecycle", "growth"] { FoldMotion.toggle(key, in: &state.openInsights) }
        try require(state.openInsights == ["structure", "cost", "lifecycle"], "Expanding one card closed another")
        FoldMotion.toggle("cost", in: &state.openInsights)
        try require(state.openInsights == ["structure", "lifecycle"], "Fold states are coupled")
        state.reset()
        try require(ChartScrub.column(CGPoint(x: 15, y: 0), width: 30, count: 3) == 1 &&
                    ChartScrub.column(nil, width: 30, count: 3) == nil &&
                    ChartScrub.nearest(3.6, count: 7) == 4 && ChartScrub.nearest(7, count: 7) == 6 &&
                    ChartScrub.callout(80, width: 190, span: 222) == 95, "Chart scrub or callout clamp")
        let original = state.report?.total.tokens
        state.grain = 2
        try require(state.report?.grain == 2 && state.report?.periods.first?.label == "2026-12", "Today ignored grain")
        let lifetime = await state.cumulativeSeries(allHistory: true, thirtyDays: true)
        try require(lifetime?.history.count == state.report?.journey.count && lifetime?.forecast.count == 30 &&
                    lifetime?.forecast.allSatisfy { $0.low <= $0.value && $0.value <= $0.high } == true,
                    "Monthly grain altered daily history or 30-day interval")
        state.range = 2
        state.grain = 1
        state.chooseClient("codex")
        state.chooseVendor("OpenAI")
        state.query = "Astra6.3"
        guard let view = state.report else { throw Problem("No filtered view") }
        try require(view.days.count == 30 && view.models.count == 1 && view.clients.count == 1 &&
                    view.periods.count == 5 && state.names == ["gpt-6.3-astra"], "Linked filters")
        state.grain = 2
        try require(state.report?.periods.count == 2 && state.report?.total.tokens == view.total.tokens, "Monthly filter")
        state.grain = 0
        state.detailMetric = .cost
        state.detailMode = .monthly
        let usd = state.details.reduce(0.0) { $0 + $1.value }
        state.fx = 7.2
        try require(usd > 0 && abs(state.details.reduce(0.0) { $0 + $1.value } - usd * 7.2) < 1e-6, "CNY matrix")
        let shares = ModelTable.shares(state.details)
        try require(shares == [1, 1], "The single filtered model must have a full bar in both months")
        state.heatMetric = .cost
        state.growthMetric = .cost
        let growth = await state.cumulativeSeries()
        try require(growth?.forecast.count == 31 && state.heatmap.count == 30 &&
                    state.heatmap.first?.value == view.days.first!.sum.cost * 7.2, "Cost lens")
        state.compositionMode = .vendors
        state.rhythmMode = .platforms
        try require(state.composition.first?.label == "OpenAI" && state.rhythm.count == 30 &&
                    state.migration.first?.parts.count == 1 && state.lifecycle.count == 1 &&
                    state.concentration?.crossing80 == 1 && state.efficiency.count == 1, "Stale lenses")
        state.rankMode = .day
        state.rankPage = 1
        state.selectedRank = state.ranking?.rows.first?.id
        try require(state.ranking?.selected?.rank == 11 && state.ranking?.selectedDays.count == 1, "Drill-down")
        state.rankMode = .week
        try require(state.rankPage == 0 && state.selectedRank == nil && state.ranking?.count == 5, "Stale page selection")
        let beforeReset = state.generation
        state.reset()
        try require(state.generation == beforeReset + 1, "Reset rebuilt intermediate reports")
        try require(state.growthMetric == .tokens && state.heatMetric == .tokens && state.detailMode == .summary &&
                    state.rankMode == .day && state.rankPage == 0 && state.selectedRank == nil, "Stale analysis modes")
        try require(state.report?.total.tokens == original && state.grain == 0 && state.vendor.isEmpty &&
                    state.query.isEmpty && state.todayForecast?.segments.count == 8, "Filters not cleared")
        state.model = "gpt-6.3-astra"
        let beforeVendor = state.generation
        state.chooseVendor("Google")
        try require(state.generation == beforeVendor + 1 && state.vendor == "Google" && state.model.isEmpty,
                    "Vendor selection rebuilt intermediate reports")
        state.model = "gemini-4-neon"
        let beforeClient = state.generation
        state.chooseClient("codex")
        try require(state.generation == beforeClient + 1 && state.vendor.isEmpty && state.model.isEmpty &&
                    state.names.contains("gpt-6.3-astra") && !state.vendors.contains("Google"),
                    "Client selection kept stale filters or rebuilt reports")
        state.range = 1
        state.grain = 1
        state.query = "Astra6.3"
        let beforeClear = state.generation
        state.clearFilters()
        try require(state.generation == beforeClear + 1 && state.range == 1 && state.grain == 0 &&
                    state.client.isEmpty && state.query.isEmpty, "Clear filters changed range or rebuilt reports")
        state.reset()
        try checkTokenUnits(state)
        print("PASS TokenState · time × grain × client × vendor × Astra search × CNY, units, ranking selection and lenses")
    }

    private func checkProjection(_ state: TokenState) throws {
        guard var book = state.book, let initial = state.analysis?.reports,
              let today = book.rows.firstIndex(where: { $0.day == book.today }),
              let closed = book.rows.firstIndex(where: { $0.day < book.today }) else {
            throw Problem("Missing growth fixture")
        }
        let key = GrowthProjection.Key(revision: initial.closedRevision, metric: .tokens)
        let baseline = GrowthProjection.Baseline(initial.report.journey, key: key)
        book.rows[today].sum.usage.input += 1000
        let live = TokenReports(book, initial.filter, previous: initial)
        let series = baseline.project(today: Double(live.report.total.tokens))
        let rebuilt = live.report.cumulative(.tokens, allHistory: true, thirtyDays: true)
        try require(live.closedRevision == key.revision && series.history.map(\.value) == rebuilt.history.map(\.value) &&
                    series.forecast.count == 30 && series.forecast.elementsEqual(rebuilt.forecast) {
                        $0.date == $1.date && $0.value == $1.value && $0.low == $1.low && $0.high == $1.high
                    }, "Intraday projection differs from a full fit")
        book.rows[closed].sum.usage.input += 1000
        let amended = TokenReports(book, initial.filter, previous: live)
        book.excludedDays.append(book.rows[closed].day)
        let estimated = TokenReports(book, initial.filter, previous: amended)
        try require(amended.closedRevision != live.closedRevision && estimated.closedRevision != amended.closedRevision,
                    "Amended or estimated history reused an old fit")
    }

    private func checkTokenUnits(_ state: TokenState) throws {
        defer { state.unit = .million }
        let millionCases: [(Double, Bool, String)] = [
            (0, false, "0"), (8_420, false, "8,420"), (9_999.6, false, "10.0K"), (174_583, false, "174.6K"),
            (999_960, false, "1.00M"), (2_053_705, false, "2.05M"), (9_999_000, false, "10.0M"),
            (52_304_098, false, "52.3M"), (784_373_711, false, "784.4M"), (1_950_610_264, false, "1,950.6M"),
            (19_739_068_711, false, "19,739.1M"), (199_200_754_362, false, "199,200.8M"),
            (10_000_000_000, true, "10,000M"), (160_000_000_000, true, "160,000M")
        ]
        for (input, compact, expected) in millionCases {
            let actual = Display.count(input, unit: .million, compact: compact)
            try require(actual == expected, "M unit \(input) compact=\(compact): \(actual) != \(expected)")
        }
        let chineseCases: [(Double, Bool, String)] = [
            (0, false, "0"), (8_420, false, "8,420"), (174_583, false, "17.46万"),
            (52_304_098, false, "5,230.41万"), (99_999_960, false, "1.00亿"),
            (784_373_711, false, "7.84亿"), (1_950_610_264, false, "19.51亿"),
            (19_739_068_711, false, "197.39亿"), (199_200_754_362, false, "1,992.01亿"),
            (10_000_000_000, true, "100亿"), (160_000_000_000, true, "1,600亿")
        ]
        for (input, compact, expected) in chineseCases {
            let actual = Display.count(input, unit: .chinese, compact: compact)
            try require(actual == expected, "CN unit \(input) compact=\(compact): \(actual) != \(expected)")
        }
        var sent: Message?
        state.forecast = { sent = $0 }
        state.unit = .chinese
        state.reset()
        try require(state.unit == .chinese && sent?.unit == "chinese", "Unit preference did not survive reset or publish")
        var panel = PanelContent()
        panel.pulse.isReady = true
        panel.pulse.today = 1_950_610_264
        try require(panel.reading == "1,950.6M", "Panel default unit")
        panel.unit = .chinese
        try require(panel.reading == "19.51亿", "Panel Chinese unit")
    }

    private func checkCumulative(_ state: TokenState) throws {
        defer { state.reset() }
        for (range, days) in [1, 7, 30, 350].enumerated() {
            state.range = range
            guard let report = state.report else { throw Problem("Missing window") }
            let caption = state.totalCaption(report, compact: false)
            let compare = range == 1 || range == 2
            try require(report.days.count == days && caption.contains("今日预计") == (range == 0), "Wrong KPI context")
            if range != 0 { try require(caption.contains("日均"), "Missing daily average") }
            let sum = report.total
            let values = [Double(sum.tokens), Double(sum.fresh), Double(sum.usage.cache), Double(sum.calls), sum.cost * 7.2]
            for metric in Metric.allCases {
                let path = report.windowCumulative(metric: metric.rawValue, fx: 7.2, grain: 0, includePrior: compare)
                try require(path.points.count == days && path.total == values[metric.rawValue] &&
                            path.points.last?.cumulative == path.total && path.hasPrior == compare &&
                            path.dailyAverage == path.total / Double(days), "KPI endpoint mismatch \(range) \(metric)")
                try require(zip(path.points, path.points.dropFirst()).allSatisfy { $0.cumulative <= $1.cumulative },
                            "Descending cumulative curve")
                if compare && metric == .total {
                    let prior = report.journey.dropLast(days).suffix(days)
                    var expected = 0.0
                    for (point, day) in zip(path.points, prior) {
                        expected += Double(day.sum.tokens)
                        try require(point.prior == expected, "Comparison was not aligned by day")
                    }
                    try require(path.priorTotal == expected && path.points.first!.cumulative < path.total, "Single-day regression")
                }
            }
        }
        state.grain = 2
        let monthly = state.report!.windowCumulative(metric: Metric.cost.rawValue, fx: nil, grain: 2, includePrior: false)
        try require(monthly.points.count == state.report!.periods.count && !monthly.hasPrior &&
                    monthly.points.last?.cumulative == state.report!.total.cost, "Monthly USD settlement")
        state.grain = 0
        state.range = 2
        state.query = "Astra6.3"
        let selected = state.report!
        let filtered = selected.windowCumulative(metric: Metric.cache.rawValue, fx: nil, grain: 0, includePrior: true)
        try require(filtered.total == Double(selected.total.usage.cache) &&
                    filtered.priorTotal == selected.journey.dropLast(30).suffix(30).reduce(0) { $0 + Double($1.sum.usage.cache) },
                    "Cache reads must follow the model filter")
        let short = AuditReport(LedgerAnalytics(at: Scenes.now, days: 9, clients: [], samples: []), state.filter)
        let early = short.windowCumulative(metric: 0, fx: nil, grain: 0, includePrior: true)
        try require(!early.hasPrior && early.points.allSatisfy { $0.prior == nil }, "Invented comparison")
        print("PASS Cumulative · 4 windows × 5 KPIs, aligned prior periods, cache reads, USD/CNY, daily captions")
    }

    func testPanelFields() throws {
        let model = Scenes.make()
        var panel = Scenes.panel(model)
        try require(panel.segments.count == 8 && panel.todayActual == model.token.daily?.total.tokens &&
                    panel.predictedRemaining == model.token.daily?.left &&
                    panel.predictedTotal == panel.segments.reduce(0) { $0 + $1.total }, "Menu forecast data")
        guard let memory = panel.memory else { throw Problem("Missing memory") }
        try require(panel.remainingBytes == memory.free + memory.cached &&
                    panel.remainingText == String(format: "%.2f GB", Double(memory.total - memory.used) / 1_073_741_824),
                    "Available memory")
        var status = Message(.status)
        model.accounts.onUpdate = { status = $0 }
        model.accounts.publish()
        func decoded(_ message: Message) throws -> Message {
            try JSONDecoder().decode(Message.self, from: JSONEncoder().encode(message))
        }
        guard let book = model.token.book else { throw Problem("Missing menu ledger") }
        panel.pulse.day = LocalDay.string(book.today)
        let summary = try decoded(TokenState.menuMessage(book))
        try require(summary.totals == panel.pulse.totals && summary.cost == panel.cost, "Menu charge and usage differ")
        panel.accounts = try decoded(status).accounts ?? []
        let now = Scenes.now
        guard let first = panel.accounts.first, let short = first.windows.first(where: { $0.title == "5h" }),
              let long = first.windows.first(where: { $0.title == "7d" }) else {
            throw Problem("Missing windows")
        }
        try require(panel.accounts.count == 5 && panel.accounts.allSatisfy { !$0.title.contains("@") } &&
                    short.remainingPercent(at: now) == 82 && long.remainingPercent(at: now) == 39 &&
                    short.countdown(at: now.addingTimeInterval(1)) == "02:13:59 后重置" &&
                    long.countdown(at: now) == "2 天 19:12:00 后重置" &&
                    short.remainingPercent(at: now.addingTimeInterval(9000)) == nil &&
                    panel.accounts.last?.available(at: now).map(\.title) == ["7d"], "Quota countdown or redaction")
        model.accounts.menuAddresses = true
        model.accounts.list.saved.reverse()
        model.accounts.publish()
        let labels = try decoded(status).accounts ?? []
        try require(labels.first?.current == true && labels.first?.title == "studio@example.com" &&
                    labels.allSatisfy { $0.title.hasSuffix("@example.com") },
                    "The private menu must put the active account first and show the full address")
        let native = StatusPanel(panel)
        let accountButton = native.subviews.first { $0.toolTip?.contains("02:14:00 后重置") == true }
        panel.now = now.addingTimeInterval(1)
        native.content = panel
        try require(accountButton?.toolTip?.contains("02:13:59 后重置") == true &&
                    native.subviews.contains { $0.toolTip?.contains("全天预测") == true } &&
                    native.subviews.contains { $0.toolTip?.contains(panel.remainingText) == true },
                    "Panel labels did not follow the new snapshot")
        let title = String(repeating: "交付任务完整标题", count: 16)
        var input = WorkUpdate()
        input.title = title
        input.note = "两台测试机都跑过啦，录屏也备好了，等你看一眼～"
        input.workspace = "/private/path"
        input.client = .codex
        input.project = "Meridian"
        input.progress = 55
        let task = try input.event(after: [], at: now)
        panel.tasks = [task]
        native.content = panel
        let row = native.layoutInfo.tasks[0]
        try require(row.font.pointSize == 12.5 && (21...36).contains(row.textHeight) &&
                    PanelLayout.TaskRow.options.contains(.truncatesLastVisibleLine) &&
                    native.subviews.contains { $0.toolTip == "Codex · " + title + "\n" + task.note + " · 正在忙活 · 55%" }, "Full menu title or stage missing")
        print("PASS Panel · 8 buckets, five masked accounts, 5h/7d to the second, available bytes, full title and stage")
    }
}
