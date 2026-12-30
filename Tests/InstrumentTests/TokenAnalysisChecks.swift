import Foundation
@testable import WorkbenchCore
@testable import Instrument

extension Core {
    func testTodayViews() throws {
        let hours: [[String: Any]] = (0..<24).map { hour in
            let actual = hour < 10 ? 100 : (hour == 10 ? 50 : 0)
            let left = hour < 10 ? 0 : (hour == 10 ? 50.6 : 100.25)
            return ["hour": hour, "actual": actual, "remaining": left]
        }
        let comparison: [String: Any] = [
            "yesterday": ["date": "2026-03-09", "available": true, "hours": Array(repeating: 75, count: 24)],
            "week": ["start": "2026-03-03", "end": "2026-03-09", "days": 7, "hours": Array(repeating: 82.5, count: 24)]
        ]
        let row: [String: Any] = [
            "actual": 1050, "remaining": 1353.85, "total": 2403.85, "lower": 1880, "upper": 2800,
            "comparisons": comparison, "hours": hours, "reliability": ["hourlyAvailable": true, "provisional": false]
        ]
        let json: [String: Any] = ["date": "2026-03-10", "generatedAt": 1_773_109_800_000,
            "model": "fixture", "cutoffHour": 10.5, "forecasts": ["all": row, "codex": row]]
        let file = Self.scratch.appending(path: "forecast.json")
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let forecast = try file.decode(Forecast.self)
        guard let view = forecast.today() else { throw Problem("Missing forecast projection") }
        equal(view, forecast.today("codex"))
        equal(view.hourly.count, 24); equal(view.segments.count, 8); equal(view.cumulative.count, 26)
        equal([view.todayActual, view.predictedRemaining, view.predictedTotal], [1050, 1354, 2404])
        equal([view.lowerTotal, view.upperTotal, view.yesterdayTotal, view.weekMeanTotal], [1880, 2800, 1800, 1980])
        equal(view.hourly[10].actual, 50); equal(view.hourly[10].predictedRemaining, 51)
        equal(view.segments[3].actual, 150); equal(view.segments[3].predictedRemaining, 151)
        equal(view.segments[3].yesterday, 225); equal(view.segments[3].weekMean, 247.5)
        for buckets in [view.segments, view.hourly] {
            equal(buckets.reduce(0) { $0 + $1.actual }, view.todayActual)
            equal(buckets.reduce(0) { $0 + $1.predictedRemaining }, view.predictedRemaining)
            equal(buckets.reduce(0) { $0 + $1.total }, view.predictedTotal)
        }
        let join = view.cumulative.first { $0.hour == 10.5 }
        equal(join?.actual, 1050); equal(join?.predicted, 1050); equal(join?.lower, 1050); equal(join?.upper, 1050)
        let last = view.cumulative.last
        equal(last?.predicted, 2404); equal(last?.lower, 1880); equal(last?.upper, 2800)
        equal(last?.weekMean, view.weekMeanTotal); equal(last?.yesterday, view.yesterdayTotal)
        for values in [view.cumulative.compactMap { $0.actual ?? $0.predicted }, view.cumulative.compactMap(\.lower),
                       view.cumulative.compactMap(\.upper), view.cumulative.compactMap(\.weekMean)] {
            equal(values, values.sorted())
        }
        for point in view.cumulative where point.predicted != nil {
            try require(point.lower! <= point.predicted! && point.predicted! <= point.upper!, "Inverted forecast band")
        }
        print("PASS Forecast · 8 × 3 h, 24 h, continuous cumulative join, interval, yesterday, week and rounded totals")
    }

    private func analysisBook() throws -> LedgerAnalytics {
        let day = try LedgerAnalytics.number("2026-03-10")
        let now = Date(timeIntervalSince1970: Double(day * 86400 - 28800 + 10 * 3600 + 1800))
        let a = Rate(model: "gpt-6.3-astra", input: 8, cacheRead: 0.4, cacheWrite: 10, output: 40,
                     source: "test", status: "matched")
        let b = Rate(model: "claude-test", input: 20, cacheRead: nil, cacheWrite: nil, output: 60,
                     source: "test", status: "matched")
        var samples = [(day: Int, client: String, model: String, hours: [Amount])]()
        for d in 0..<69 {
            var slots = Array(repeating: Amount(), count: 24)
            let amount = Amount(Usage(1_000_000, 100_000, 2_000_000, 20_000), 2, 13, a)
            slots[10] = amount
            if d == 3 { slots[9] = amount }
            samples.append((d, "codex", a.model, slots))
            if d > 0 {
                slots[9] = Amount()
                slots[10] = Amount(Usage(100_000, 300_000), 5, 0, b)
                samples.append((d, "claude", b.model, slots))
            }
        }
        return LedgerAnalytics(at: now, days: 69, clients: ["codex", "claude"], samples: samples)
    }

    func testTokenDimensions() throws {
        var book = try analysisBook()
        let alias = book.model(0, "OpenAI/GPT_6.3 Astra", "azure")
        equal(book.models[alias].group, 0)
        equal(book.models[alias].vendor, "OpenAI")
        equal(book.models[alias].matches("Astra6.3"), true)
        equal(book.models[alias].matches("codex / astra"), true)
        let grok = book.model(1, "xai/grok-4", "other")
        equal(book.models[grok].vendor, "xAI")
        let kimiShort = book.model(1, "k3.1-pro", "unknown")
        equal(book.models[kimiShort].vendor, "月之暗面 Moonshot")
        let minimax = book.model(1, "minimax-m2.5-free", "opencode")
        equal(book.models[minimax].vendor, "MiniMax")
        let hunyuan = book.model(1, "hy4-flash-free", "unknown")
        equal(book.models[hunyuan].vendor, "腾讯混元")
        let step = book.model(1, "step-5-preview", "tencent")
        equal(book.models[step].vendor, "阶跃星辰")
        let auto = book.model(1, "auto", "tencent")
        equal(book.models[auto].vendor, "其他厂商")
        let nvidia = book.model(1, "nemotron-3-super-free", "opencode")
        equal(book.models[nvidia].vendor, "NVIDIA")
        let arcee = book.model(1, "trinity-large-preview-free", "opencode")
        equal(book.models[arcee].vendor, "Arcee AI")
        let zhipu = book.model(1, "qingyan-v1", "unknown")
        equal(book.models[zhipu].vendor, "智谱 AI")
        let report = AuditReport(book, AuditFilter())
        equal(report.days.count, 69)
        equal(report.total.tokens, 245_600_000); equal(report.total.calls, 480); equal(report.total.cost, 2270)
        for grain in 0...2 {
            var filter = AuditFilter()
            filter.grain = grain
            let view = AuditReport(book, filter)
            equal(view.periods.count, [69, 11, 3][grain])
            equal(view.cumulative(.tokens).history.first?.day, [0, 3, 30][grain] + view.days[0].day)
            equal(view.periods.first?.label, ["2026-01-01", "2025-12-29", "2026-01"][grain])
            equal(view.periods.reduce(0) { $0 + $1.sum.tokens }, report.total.tokens)
            equal(view.periods.reduce(0) { $0 + $1.sum.exactCost }, report.total.exactCost)
        }
        let daily = report.leaderboard(.day, page: 1, selectedID: "2026-01-04")
        equal(daily.podium.map(\.rank), [1, 2, 3]); equal(daily.podium.first?.id, "2026-01-04")
        equal(daily.rankedTokens, report.total.tokens)
        equal(daily.rows.map(\.rank), Array(11...17)); equal(daily.pages, 10)
        equal(daily.selected?.period.models.count, 2); equal(daily.selectedDays.count, 1)
        let week = report.leaderboard(.week, selectedID: "2025-12-29")
        equal(week.count, 11); equal(week.selected?.start, "2026-01-01"); equal(week.selected?.end, "2026-01-04")
        let month = report.leaderboard(.month, selectedID: "2026-01")
        equal(month.rankedTokens, 108_320_000)
        equal(month.count, 3); equal(month.selected?.monthTotal, 111_840_000)
        equal(month.selectedDays.count, 10); equal(month.selected?.period.sum.tokens, 37_920_000)
        equal(month.podium.map(\.id), ["2026-01", "2026-02", "2026-03"])
        let trend = report.rhythm(.usage)
        equal(trend[5].mean7, nil); equal(trend[6].mean7, Double(27_360_000) / 7)
        equal(trend.last?.meanChange, 0)
        let stack = report.rhythm(.platforms)
        equal(stack[0].platforms.map(\.tokens), [3_120_000, 0])
        let cache = report.rhythm(.cache)[0]
        equal(cache.read, 2_000_000); equal(cache.write, 20_000)
        equal(cache.hitRate, 2_000_000.0 / 3_020_000)
        let calls = report.rhythm(.calls)[0]
        equal(calls.calls, 2); equal(calls.tokensPerCall, 1_560_000)
        for mode in DetailMode.allCases {
            for metric in DetailMetric.allCases {
                let rows = report.details(mode, metric: metric, fx: 7)
                equal(rows.count, [2, 6, 137][mode.rawValue])
                let value = [245_600_000.0, 15_890, 480][metric.rawValue]
                equal(rows.reduce(0) { $0 + $1.value }, value)
            }
        }
        for mode in CompositionMode.allCases {
            let slices = report.composition(mode)
            equal(slices.count, mode == .tokenTypes ? 4 : 2)
            equal(slices.reduce(0) { $0 + $1.tokens }, report.total.tokens)
            try require(abs(slices.reduce(0) { $0 + $1.share } - 1) < 1e-12, "Composition shares")
        }
        try testLenses(report)
        print("PASS Dimensions · Shanghai day/week/month, 4 rhythms, 3 rankings, paging and drill, 9 tables, 3 compositions")
    }

    private func testLenses(_ report: AuditReport) throws {
        let pareto = report.pareto
        equal(pareto.crossing80, 1); equal(pareto.share(ofTop: 2), 1)
        equal(pareto.topFifthShare, 218_400_000.0 / 245_600_000)
        let costs = report.costs(fx: 7)
        equal(costs.periods.count, 69); equal(costs.total.billed, 15890)
        let breakdown = costs.total.input + costs.total.output + costs.total.cacheRead + costs.total.cacheWrite
        try require(abs(breakdown - 15890) < 1e-8 && abs(costs.total.saved - 7448) < 1e-8, "Cost components or savings")
        // Independent DSH growth-forecast.js output for the 69-day series above, in USD.
        let expected = [(354720035.40860516, 316791042.50326526, 392649028.31394506),
                        (3292.9999997658633, 2941.411020587151, 3644.588978944576),
                        (696.9999903423002, 622.420509910452, 771.5794707741483),
                        (39799999.263517484, 35538314.66741188, 44061683.85962309)]
        for metric in GrowthMetric.allCases {
            let path = report.cumulative(metric, fx: 7)
            equal(path.history.last?.value, report.total.value(metric.rawValue) * (metric == .cost ? 7 : 1))
            equal(path.history.last?.day, report.days.last?.day)
            equal(path.forecast.count, 31); equal(path.forecast.last?.date, "2026-04-10")
            let last = path.forecast.last!, target = expected[metric.rawValue]
            let rate = metric == .cost ? 7.0 : 1.0
            try require(abs(last.value / rate - target.0) < 1e-5 && abs(last.low / rate - target.1) < 1e-5 &&
                        abs(last.high / rate - target.2) < 1e-5,
                        "DSH growth drift \(metric) · \(last.value) \(last.low) \(last.high)")
            var prior = path.history.last!.value
            for point in path.forecast {
                try require(point.value >= prior && point.low <= point.value && point.high >= point.value, "Growth band")
                prior = point.value
            }
        }
        equal(report.heatmap(.tokens).count, 69); equal(report.heatmap(.cost, fx: 7)[0].value, 91)
        equal(report.efficiency().first?.tokensPerCall, 1_560_000)
        equal(report.efficiency().first?.hitRate, 2_000_000.0 / 3_020_000)
        for period in report.migration {
            equal(period.parts.map(\.label), ["codex", "claude"])
            equal(period.parts.reduce(0) { $0 + $1.share }, 1)
        }
        let life = report.lifecycle
        equal(life[0].first, "2026-01-01"); equal(life[0].last, "2026-03-10")
        equal(life[0].peak, "2026-01-04"); equal(life[0].activeDays, 69); equal(life[1].activeDays, 68)
        print("PASS Lenses · Pareto, cached savings, four monthly bands, calendar, efficiency, shares and lifecycle")
    }
}
