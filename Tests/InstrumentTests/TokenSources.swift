import Foundation
import Synchronization
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testDSH() async throws {
        let folder = Self.scratch.appending(path: "token-fixture-" + UUID().uuidString)
        try PrivateFile.directory(folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        func save(_ path: String, _ value: Any) throws {
            let url = folder.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: value).write(to: url)
        }
        let model = "gpt-6.3-astra", catalog = ".codex/tokscale-token-report/", dsh = ".dsh/token-overview/"
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let day = Int(now.timeIntervalSince1970 + 28800) / 86400
        let date = LocalDay.string(day), yesterday = LocalDay.string(day - 1)
        let ms: UInt64 = 1_800_000_000_000
        func line(_ client: String, _ modelID: String, _ tokens: Int, _ cost: Double) -> [String: Any] {
            ["client": client, "modelId": modelID, "providerId": client == "codex" ? "openai" : "google",
             "tokens": ["input": tokens, "output": 0, "cacheRead": 0, "cacheWrite": 0, "reasoning": 0],
             "messages": 2, "cost": cost]
        }
        let closed = [line("codex", model, 600, 7), line("antigravity-extension", "gemini-4-neon", 500, 3)]
        let contribution: [String: Any] = ["date": yesterday, "clients": closed, "totals": ["processedTokens": 1100]]
        try save(catalog + "locked-history.json", ["lockedThrough": yesterday, "contributions": [contribution]])
        let official: [String: Any] = ["model": model, "input": 8, "output": 40, "cacheRead": 0.4,
                                       "source": "OpenAI", "status": "matched", "matchedKey": model]
        try save(catalog + "official-pricing-cache.json", ["sources": ["openai": [
            "rows": [model: official], "fetchedAt": "2020-01-01T00:00:00Z", "parserRevision": 2]]])
        try save(dsh + "active.json", ["slot": "a", "generatedAt": ms])
        try save(dsh + "a/runtime.json", ["pricingRows": [official.merging(["input": 90]) { _, new in new },
            ["model": "runtime", "input": 2, "output": 5, "source": "runtime"]]])
        for (db, name, input) in [("litellm", "neon", 3.0), ("models-dev", "hydrogen", 1.5)] {
            let price = ["input_cost_per_token": input / 1e6, "output_cost_per_token": 15e-6,
                         "cache_read_input_token_cost": 0.15e-6]
            try save(".config/tokscale/cache/pricing-" + db + ".json", ["data": ["gemini/gemini-4-" + name: price]])
        }
        let prices = Pricing.read(folder)
        equal(prices.find(model)?.input, 8)
        equal(prices.find("runtime")?.input, 2)
        // A light hit must not read either fallback. Add routes after the light table was loaded.
        let routes = ["openai/runtime": 7.0, "cloud/variant": 8.0, "google/variant": 5.0,
                      "gemini/gemini-4-neon": 3.0, "free": 0.0]
        let entries = routes.mapValues { ["input_cost_per_token": $0 / 1e6, "output_cost_per_token": 15e-6] }
        try save(".config/tokscale/cache/pricing-litellm.json", ["data": entries])
        prices.prepare(["openai/runtime", "variant-tiered-low", "free", "missing"])
        equal(prices.find("openai/runtime")?.input, 7)
        equal(prices.find("variant-tiered-low")?.matchedKey, "google/variant")
        equal(prices.find("free")?.input, 0)
        equal(prices.find("missing") == nil, true)
        equal(prices.find("gemini-4-neon")?.input, 3)
        equal(prices.find("gemini-4-hydrogen-tiered-high")?.input, 1.5)
        let reloaded = Pricing.read(folder)
        equal(reloaded.find("variant-tiered-low")?.matchedKey, "google/variant")
        var updated = entries
        updated["google/variant"] = ["input_cost_per_token": 9e-6, "output_cost_per_token": 15e-6]
        try save(".config/tokscale/cache/pricing-litellm.json", ["data": updated])
        equal(prices.find("cloud/variant")?.input, 8)
        equal(Pricing.read(folder).find("variant-tiered-low")?.input, 9)
        try save(dsh + "a/runtime.json", ["pricingRows": [["model": "runtime", "input": 4, "output": 5, "source": "runtime"]]])
        let refreshed = Pricing.read(folder)
        equal(refreshed.find("runtime")?.input, 4)
        equal(refreshed.find(model)?.input, 8)
        let series = #"{"inputTokens":[1,100],"cacheReadTokens":[0,8],"cacheWriteTokens":[0,12],"calls":[1,2],"cost":[0,3]}"#
        let reportURL = folder.appending(path: dsh + "a/dashboard.data.json")
        let reportData = """
        {"days":["\(yesterday)","\(date)"],"modelCatalog":[{"model":"\(model)","provider":"openai","client":"codex","label":"\(model)"}],
        "dailyClients":{"codex":\(series)},"dailyModels":{"\(model)":\(series)}}
        """
        try Data(reportData.utf8).write(to: reportURL)
        let compact = try DailyReport.read(reportURL, clientTotalsOnly: true)
        equal(compact.dailyModels.isEmpty, true)
        let full = try DailyReport.read(reportURL, clientTotalsOnly: false)
        equal(full.dailyModels.count, 1)
        for _ in 0..<2 {
            let openDays = try DailyReport.recent(reportURL, after: yesterday, clientTotalsOnly: false, cache: folder.ledgerCache)
            equal(openDays.days, [date])
            equal(openDays.day(date, through: ms)?.lines.first?.usage, full.day(date, through: ms)?.lines.first?.usage)
        }
        let slot = (0..<24).map { ["tokens": $0 == 2 ? 120 : 0] }
        let hourly: [String: Any] = ["date": date, "hours": ["codex": slot], "totals": ["codex": ["tokens": 120]],
                                     "observedThrough": ms]
        try save(dsh + "hourly-history.json", ["clients": TokenSource.clients, "timeZone": "Asia/Shanghai",
                                             "updatedAt": ms + 2, "days": [hourly]])
        // One open hour can be newer than the settled report when the local files are rotated.
        let open = Int((ms / 1000 + 28800) / 3600 % 24)
        var ahead = hourly
        var bins = slot
        bins[open]["tokens", default: 0] += 18
        ahead["hours"] = ["codex": bins]
        let newer = try JSONDecoder().decode(Hourly.Day.self, from: JSONSerialization.data(withJSONObject: ahead))
        var dayView = full.day(date, through: ms)!
        dayView.attach(newer, forecast: nil)
        equal(dayView.hours["codex"]?.map(\.tokens), slot.map { UInt64($0["tokens"]!) })
        let hours = (0..<24).map { (index: Int) -> [String: Double] in
            ["hour": Double(index), "actual": index == 2 ? 120.0 : 0.0, "remaining": index == 23 ? 12.4 : 0.0]
        }
        let prediction: [String: Any] = ["actual": 120, "remaining": 12.4, "total": 132.4, "lower": 124, "upper": 150,
            "calls": ["actual": 2, "total": 4.5], "cost": ["actual": 3, "total": 9.5],
            "comparisons": ["yesterday": ["date": yesterday, "available": true, "hours": Array(repeating: 20, count: 24)]],
            "hours": hours]
        try save(dsh + "forecast.json", ["date": date, "model": "bounded-forest-kernel-v4",
                                          "generatedAt": ms, "forecasts": ["all": prediction]])
        var log = Bytes()
        func record(_ rid: String, _ time: UInt64, _ tokens: UInt64) {
            let u = Usage(tokens)
            Fact(thread: "t", id: rid, model: rid.hasPrefix("ag/") ? "1535" : model, turn: "1", ms: time, usage: u).encode(&log)
            log.put(UInt8(1))
            u.store(&log)
        }
        record("old", ms - 86_400_000, 900)
        record("at-cutoff", ms, 400)
        record("total/123", ms + 1, 4_000_000_000)
        record("real", ms + 2, 1_000_000)
        record("ag/one", ms + 3, 1_000_000)
        try log.frame(2, 1, 5).write(to: folder.appending(path: "usage.log"))
        let source = TokenSource(base: folder, fetch: { nil })
        let feed = LedgerFeed(base: folder, source: source)
        let book = try await feed.load(root: folder, now: now)
        let all = AuditReport(book, AuditFilter())
        equal(book.locked, 1)
        equal(all.total.tokens, 2_001_220)
        equal(all.total.cost, 24)
        equal(all.total.calls, 8)
        equal(all.prediction?.hours.count, 24)
        equal(all.prediction?.lower, 124)
        equal(all.prediction?.upper, 150)
        equal(all.prediction?.comparisons?.yesterday?.hours?.count, 24)
        equal(all.prediction?.calls?.total, 4.5)
        equal(all.prediction?.cost?.total, 9.5)
        equal(all.left, 12)
        var raw = LedgerPulse()
        raw.day = date
        raw.today = 4_000_000_000
        let resident = TokenSource(base: folder, clientTotalsOnly: true, fetch: { nil })
        let panel = raw.projected(try await resident.snapshot(root: folder, after: yesterday, now: now))
        equal(panel.today, all.days.last?.sum.tokens)
        equal(panel.todayForecast?.segments, all.todayForecast?.segments)
        equal(panel.todayForecast?.predictedTotal, panel.today + 12)
        equal(panel.cached, 20)
        equal(book.nativeDate, Date(timeIntervalSince1970: Double(ms + 3) / 1000))
        equal(panel.hours, all.hourly.map(\.sum.tokens))
        let second = try await feed.load(root: folder, now: now)
        equal(AuditReport(second, AuditFilter()).total.tokens, all.total.tokens)
        let online = try JSONDecoder().decode(TokenStatus.self, from: JSONSerialization.data(withJSONObject:
            ["usage": [["date": date, "observedAt": ms + 2, "clients": [line("codex", model, 220, 5)]]]]))
        let live = LedgerFeed(base: folder, source: TokenSource(base: folder, fetch: { online }))
        let latest = try await live.load(root: folder, now: now)
        let liveReport = AuditReport(latest, AuditFilter())
        equal(liveReport.total.tokens, 1_001_320)
        let menuSource = TokenSource(base: folder, clientTotalsOnly: true, fetch: { online })
        let menu = raw.projected(try await menuSource.snapshot(root: folder, after: yesterday, now: now))
        try require(liveReport.hourlyComplete && menu.hours[2] == 120 && menu.hours[open] == 1_000_100 &&
                    menu.todayForecast != nil && menu.todayForecast?.segments == liveReport.todayForecast?.segments,
                    "Hourly and online snapshots from the same hour must preserve closed buckets and today's forecast")
        let next = try await feed.load(root: folder, now: now.addingTimeInterval(86400))
        equal(AuditReport(next, AuditFilter()).prediction == nil, true)
        let reads = Mutex(0)
        let gated = LedgerFeed(base: folder, source: TokenSource(base: folder, fetch: {
            reads.withLock { $0 += 1 }
            return online
        }))
        let store = ConfigStore(profile: folder, root: folder)
        try History.empty().write(to: folder.appending(path: "history.bin"))
        for sources in [["dsh"], [], ["codex"], ["dsh"]] {
            try store.update { $0.usage.sources = sources }
            let data = try await gated.load(root: folder, now: now)
            let local = !sources.contains("dsh")
            equal(data.locked, local ? 0 : 1)
            equal(AuditReport(data, AuditFilter()).total.tokens, local ? 2_001_300 : 1_001_320)
            if local {
                equal(data.prices.find("runtime")?.matchedKey, "openai/runtime")
                equal(reads.withLock { $0 }, 1)
            }
        }
        equal(reads.withLock { $0 }, 2)
        print("PASS DSH · all-client locks, both baselines, response boundary, stale prices, 24 hours, menu")
    }
}
