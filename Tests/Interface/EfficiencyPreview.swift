import Foundation
@testable import Dashboard
@testable import Instrument
@testable import MenuPanel
@testable import WorkbenchCore

extension Workspace {
    // Keep the shared presentation, user preferences and live services out of the preview fixture.
    static func tourPreview(for original: WorkbenchConfig) -> Workspace {
        let demo = Workspace(profile: nil, root: nil, now: Scenes.now, actions: Scenes.inertConversations)
        var config = Scenes.legacyConfig
        TourEfficiency.configure(&config)
        config.agentDisplayName = original.agentDisplayName
        config.sidebar = original.sidebar
        config.home = original.home
        config.runtime = RuntimeConfig()
        config.collaboration.mode = .free
        demo.config.save { $0 = config }

        demo.agent.poster = 0.4
        demo.agent.routing.overview = Scenes.sampleScope()
        demo.token.unit = .chinese
        demo.token.range = 3
        demo.token.install(TourLedger.sample())

        let delivery = demo.delivery
        delivery.data = Scenes.factory(withHolds: true)
        delivery.stageFocusID = delivery.workflow.approval?.rawValue
        delivery.fixedStageAnchor = .leading
        delivery.installed = delivery.skillAgents.map(\.client)

        let board = demo.board
        board.snapshot = BoardSample.snapshot(now: Scenes.now, latest: delivery.data.tasks.map(\.latest))
        board.selectedDay = board.snapshot.today
        board.schedule = BoardSample.schedule
        board.showBrief()
        demo.settingsSection = 1
        return demo
    }
}

// Reuse the production aggregators. There are no repositories, credentials or user files behind these rows.
@MainActor enum TourEfficiency {
    private static let examples: [(name: String, adapter: CIAdapter, commits: Int, minutes: Int)] = [
        ("Core Platform", .codeup, 892, 41), ("Desktop Studio", .github, 318, 29),
        ("Web Portal", .codeup, 174, 36), ("CLI Harness", .gitlab, 102, 24)
    ]

    static func configure(_ config: inout WorkbenchConfig) {
        config.projects = examples.map {
            ProjectRule(id: $0.name.lowercased().replacingOccurrences(of: " ", with: "-"), name: $0.name)
        }
        config.workspaces = zip(config.projects, examples).map { rule, sample in
            var entry = WorkspaceEntry(id: rule.id, path: "~/Projects/" + rule.id, name: rule.name, projectID: rule.id)
            entry.ciAdapter = sample.adapter
            return entry
        }
    }

    static func install(in demo: Workspace) {
        let config = demo.config.value
        let now = Scenes.now
        let ledger = EfficiencyLedger(now: now, config: config, tasks: deliveries(config, now: now), book: demo.token.book)
        var snapshot = RepositorySnapshot()
        snapshot.repositories = config.workspaces.enumerated().map { index, entry in
            let status = RepositoryStatus(entry.ciAdapter, synced: now.addingTimeInterval(-180), ready: true)
            return RepositoryActivity(id: entry.id, name: entry.name, project: entry.name, status: status,
                                      days: commits(index, today: ledger.today), runs: runs(index, now: now))
        }
        demo.efficiency.install(snapshot, ledger: ledger, rules: config.projects)
    }

    private static func commits(_ index: Int, today: Int) -> [CommitDay] {
        let rhythm = [66, 41, 17, 90, 78, 72, 74, 37, 25, 95, 103, 81, 78, 48, 24, 83, 94, 71, 79, 54, 27, 91, 86, 60, 75, 63, 34, 61, 45, 18]
        let subjects = ["feat: 支持工作区分组", "fix: 恢复窗口大小", "test: 核对表单筛选", "docs: 补充命令示例"]
        let hours = [8, 9, 10, 10, 11, 11, 12, 13, 14, 14, 15, 15, 15, 16, 17, 18, 19, 20, 20, 21, 22, 23]
        let weights = rhythm.indices.map { day in
            day == 29 && index > 1 ? 0 : max(0, rhythm[day] + (day * (5 + index) + 2 * index) % 19 - 12)
        }
        let weight = weights.reduce(0, +)
        let total = examples[index].commits
        var sum = 0, rows = [CommitDay]()
        for offset in 0..<90 {
            let previous = sum * total / weight
            sum += weights[offset % 30]
            let count = sum * total / weight - previous
            guard count > 0 else { continue }
            var day = CommitDay(day: today - 89 + offset, merge: false)
            day.subject = subjects[index]
            for n in 0..<count {
                let slot = (n * 7 + offset) % (offset == 89 ? 6 : hours.count)
                day.hours[hours[slot]] += 1
                let pick = (offset * 13 + n * 27) % 100
                let kind = [31, 73, 84, 92, 96, 100].firstIndex { pick < $0 }!
                day.types[kind] += 1
            }
            rows.append(day)
            if count >= 8 {
                var merge = CommitDay(day: day.day, merge: true)
                merge.hours[10] = count / 8
                merge.types[6] = merge.count
                merge.subject = "Merge: 合入功能分支"
                rows.append(merge)
            }
        }
        return rows
    }

    private static func runs(_ index: Int, now: Date) -> [CIRun] {
        let count = [28, 12, 10, 7][index], failures = [5, 1, 1, 2][index]
        let gates = ["typecheck", "test", "build"]
        var runs = [CIRun]()
        for i in 0..<count {
            let date = now.addingTimeInterval(-Double(3_600 + i * 29 * 86_400 / count + index * 900))
            let number = 120 + i
            let branch = "feature/update-\(number)"
            let passed = i % (count / failures) != 0 || i / (count / failures) >= failures
            runs.append(CIRun(date: date, change: number, branch: branch, passed: passed,
                              failed: passed ? [] : [gates[(i + index) % gates.count]]))
            if !passed && i > 0 {
                runs.append(CIRun(date: date.addingTimeInterval(900), change: number, branch: branch, passed: true))
            }
        }
        return runs
    }

    private static func deliveries(_ config: WorkbenchConfig, now: Date) -> [WorkItem] {
        let names = WorkProject.Names(rules: config.projects)
        return (0..<64).map { i in
            let sample = examples[i < 44 ? 0 : (i - 44) % 3 + 1]
            let end = now.addingTimeInterval(-Double(i * 38_000 + 60))
            let duration = Double(sample.minutes * 60)
            var task = WorkUpdate()
            task.id = "sample-\(i)"
            task.client = .codex
            task.project = sample.name
            task.title = "核对交付记录"
            var events = [WorkEvent]()
            for (stage, fraction) in [(WorkStage.code, 1.0), (.check, 0.4), (.verify, 0.2), (.delivered, 0)] {
                task.stage = stage
                task.state = fraction == 0 ? .done : .working
                task.rework = stage == .check && i < 9
                let at = end.addingTimeInterval(-duration * fraction)
                events.append(try! task.event(after: events, at: at, names: names, workflow: config.workflow))
            }
            return WorkItem(events, names: names)!
        }
    }
}

// A fixed illustration, independent of the user's price feeds, ingest directories and ledger.
@MainActor private enum TourLedger {
    private struct Model {
        let name, client: String
        let tokens, cached, generated: UInt64
        let rates: SIMD3<Double>

        init(_ name: String, _ client: String, _ tokens: UInt64, _ cached: UInt64, _ generated: UInt64,
             _ input: Double, _ read: Double, _ output: Double) {
            self.name = name
            self.client = client
            self.tokens = tokens
            self.cached = cached
            self.generated = generated
            rates = SIMD3(input, read, output)
        }

        func amount(_ from: Double, _ to: Double) -> Amount {
            func span(_ count: UInt64) -> UInt64 {
                UInt64((to * Double(count)).rounded()) - UInt64((from * Double(count)).rounded())
            }
            let cache = span(cached), output = span(generated), input = span(tokens) - cache - output
            var value = Amount()
            value.usage = Usage(input, output, cache, 0)
            let usd = SIMD3(Double(input), Double(cache), Double(output)) * rates / 1e6
            value.usd = SIMD4(usd.x, usd.z, usd.y, 0)
            value.savings = Double(cache) * (rates.x - rates.y) / 1e6
            return value
        }
    }

    // Processed, cached and output tokens. Illustrative USD per million for input, cache reads and output.
    private static let models = [
        Model("gpt-6.3-astra", "codex", 148_440_000_000, 143_795_000_000, 3_000_000_000, 8, 0.4, 40),
        Model("gemini-4-neon", "antigravity-extension", 101_060_000_000, 87_050_000_000, 3_773_000_000, 3, 0.3, 15),
        Model("claude-opus-4.8", "claude", 74_550_000_000, 66_700_000_000, 2_010_000_000, 5, 0.5, 25),
        Model("deepseek-v4-pro", "dsh", 62_550_000_000, 50_901_000_000, 2_040_000_000, 0.66, 0.022, 1.98),
        Model("kimi-k3.1-pro", "opencode", 39_540_000_000, 31_720_000_000, 1_190_000_000, 0.95, 0.19, 4),
        Model("claude-sonnet-4.6", "claude", 21_120_000_000, 18_440_000_000, 540_000_000, 3, 0.3, 15),
        Model("gpt-6.2-sol", "codex", 10_370_000_000, 8_730_000_000, 330_000_000, 2, 0.1, 10),
        Model("gemini-4-hydrogen", "antigravity-cli", 6_570_000_000, 5_300_000_000, 205_000_000, 1.5, 0.15, 9),
        Model("deepseek-v4-flash", "dsh", 4_183_693_306, 3_300_291_000, 165_426_000, 0.22, 0.007, 0.66)
    ]

    static func sample() -> LedgerAnalytics {
        let total = models.reduce(UInt64(0)) { $0 + $1.tokens }
        let daily = dayShares(total)
        let rhythm = [23, 17, 15, 14, 12, 14, 23, 42, 74, 85, 88, 84, 86, 93, 102, 108, 103, 91, 79, 70, 58, 46, 33, 23]
        var rows = [(day: Int, client: String, model: String, hours: [Amount])]()
        var history = [[UInt64]]()
        var accumulated = 0.0
        var tokens: UInt64 = 0
        func calls(_ n: UInt64) -> UInt64 { n * 3_495_386 / total }
        for day in daily.indices {
            let hours = day == daily.count - 1 ? 12 : 24
            let scale = daily[day] / Double(rhythm.prefix(hours).reduce(0, +))
            var counts = [UInt64](repeating: 0, count: 24)
            for model in models {
                var amounts = [Amount](repeating: Amount(), count: 24)
                var start = accumulated
                for h in 0..<hours {
                    let end = start + Double(rhythm[h]) * scale
                    var amount = model.amount(start, end)
                    amount.calls = calls(tokens + amount.tokens) - calls(tokens)
                    tokens += amount.tokens
                    counts[h] += amount.tokens
                    amounts[h] = amount
                    start = end
                }
                rows.append((day, model.client, model.name, amounts))
            }
            accumulated += daily[day]
            history.append(counts)
        }
        let current = history.removeLast()
        let prediction = Scenes.sampleForecast(current, Array(history.suffix(7).reversed()), remainingMillions: 1754)
        let clients = ["codex", "antigravity-extension", "claude", "dsh", "opencode", "antigravity-cli"]
        return LedgerAnalytics(at: Scenes.now, days: daily.count, clients: clients, samples: rows, forecast: prediction)
    }

    // Normalize each period separately so selecting a shorter range uses the same daily history.
    private static func dayShares(_ total: UInt64) -> [Double] {
        let month = 60_462_000_000.0, week = 13_649_000_000.0, today = 1_036_000_000.0
        func distribute(_ days: Range<Int>, _ amount: Double) -> [Double] {
            let profile = days.map { day in
                let d = Double(day)
                let weekday = [0.92, 1.08, 1.0, 0.97, 0.86, 0.55, 0.46][day % 7]
                let season = 1 + 0.17 * sin(d / 12) + 0.11 * cos(d / 3.8)
                return weekday * season * (0.35 + d / 350) * (day % 23 == 8 ? 1.48 : 1)
            }
            let scale = amount / (Double(total) * profile.reduce(0, +))
            return profile.map { $0 * scale }
        }
        return distribute(0..<320, Double(total) - month) + distribute(320..<343, month - week)
            + distribute(343..<349, week - today) + [today / Double(total)]
    }
}
