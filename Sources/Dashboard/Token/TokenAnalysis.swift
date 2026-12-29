import Foundation
import Instrument
import WorkbenchCore

// One snapshot for both time windows. An unfiltered daily view shares the menu report.
struct TokenReports: Sendable {
    let filter: AuditFilter
    let daily, report, comparison: AuditReport
    let closedRevision: Int
    static let today: AuditFilter = {
        var filter = AuditFilter()
        filter.range = 0
        return filter
    }()

    init(_ book: LedgerAnalytics, _ filter: AuditFilter, daily: AuditReport? = nil, previous: TokenReports? = nil) {
        self.filter = filter
        let today = Self.today
        self.daily = daily ?? AuditReport(book, today)
        report = filter == today ? self.daily : AuditReport(book, filter)
        if let previous {
            closedRevision = previous.closedRevision + (Self.sameHistory(previous.report, report) ? 0 : 1)
        } else { closedRevision = 0 }
        if filter.range == 0 {
            var baseline = filter
            baseline.range = filter.grain == 0 ? 2 : 4
            comparison = AuditReport(book, baseline)
        } else {
            comparison = report
        }
    }
    // Compare once with the rest of the report work, never from a chart or pointer handler.
    private static func sameHistory(_ a: AuditReport, _ b: AuditReport) -> Bool {
        guard a.journey.last?.day == b.journey.last?.day, a.journey.count == b.journey.count else { return false }
        return a.journey.dropLast().elementsEqual(b.journey.dropLast()) { lhs, rhs in
            lhs.day == rhs.day && lhs.estimated == rhs.estimated &&
                lhs.sum.tokens == rhs.sum.tokens && lhs.sum.calls == rhs.sum.calls &&
                lhs.sum.usage.output == rhs.sum.usage.output && lhs.sum.cost == rhs.sum.cost
        }
    }
}

// Each lens holds only its last selection. Replacing the reports drops every old result.
private struct Lens<Key: Equatable, Value> {
    private var entry: (key: Key, value: Value)?

    mutating func read(_ key: Key, _ compute: () -> Value) -> Value {
        if let entry, entry.key == key { return entry.value }
        let result = compute()
        entry = (key, result)
        return result
    }
}

private struct RankingKey: Equatable {
    let mode: RankMode
    let page: Int
    let expanded: Bool
    let selected: String?
}

private struct DetailKey: Equatable {
    let mode: DetailMode
    let metric: DetailMetric
    let fx: Double?
}

private struct HeatKey: Equatable {
    let metric: HeatMetric
    let fx: Double?
}

@MainActor final class TokenAnalysis {
    let reports: TokenReports
    let generation: Int

    init(_ reports: TokenReports, generation: Int) {
        self.reports = reports
        self.generation = generation
    }

    private lazy var models = reports.report.catalog.filter {
        reports.filter.client < 0 || $0.client == reports.filter.client
    }
    private func options(_ values: [String]) -> [String] {
        var choices = [String]()
        for value in values.sorted() where !value.isEmpty && value != choices.last { choices.append(value) }
        return choices.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    lazy var vendors = options(models.map(\.vendor))
    lazy var names = options(models.filter { reports.filter.vendor.isEmpty || $0.vendor == reports.filter.vendor }.map(\.name))
    lazy var milestones = Dictionary(reports.report.milestones.map { ($0.index, $0) },
                                     uniquingKeysWith: { _, latest in latest })
    lazy var concentration = reports.report.pareto
    lazy var migration = reports.comparison.migration
    lazy var lifecycle = reports.report.lifecycle
    fileprivate var rhythm = Lens<RhythmMode, [RhythmPoint]>()
    fileprivate var ranking = Lens<RankingKey, UsageRanking>()
    fileprivate var details = Lens<DetailKey, [ModelDetail]>()
    fileprivate var composition = Lens<CompositionMode, [Portion]>()
    fileprivate var costs = Lens<Double?, (total: CostStructure, periods: [CostStructure])>()
    fileprivate var heatmap = Lens<HeatKey, [ActivityCell]>()
    fileprivate var recent = Lens<HeatKey, [ActivityCell]>()
    fileprivate var efficiency = Lens<Double?, [ModelEfficiency]>()
}

extension TokenState {
    var vendors: [String] { analysis?.vendors ?? [] }
    var names: [String] { analysis?.names ?? [] }
    func chooseClient(_ value: String) {
        client = value
        if !vendor.isEmpty && !vendors.contains(vendor) { vendor = "" }
        if !model.isEmpty && !names.contains(model) { model = "" }
    }
    func chooseVendor(_ value: String) {
        vendor = value
        if !model.isEmpty && !names.contains(model) { model = "" }
    }
    var todayForecast: TodayForecast? { report?.todayForecast }
    var rhythm: [RhythmPoint] {
        guard let analysis else { return [] }
        return analysis.rhythm.read(rhythmMode) { analysis.reports.comparison.rhythm(rhythmMode) }
    }
    var ranking: UsageRanking? {
        guard let analysis else { return nil }
        let key = RankingKey(mode: rankMode, page: rankPage, expanded: rankExpanded, selected: selectedRank)
        return analysis.ranking.read(key) {
            let report = analysis.reports.comparison
            return report.leaderboard(key.mode, page: key.page, size: key.expanded ? max(7, report.days.count) : 7,
                                      selectedID: key.selected)
        }
    }
    var details: [ModelDetail] {
        guard let analysis else { return [] }
        let key = DetailKey(mode: detailMode, metric: detailMetric, fx: fx)
        return analysis.details.read(key) { analysis.reports.report.details(key.mode, metric: key.metric, fx: key.fx) }
    }
    var composition: [Portion] {
        guard let analysis else { return [] }
        return analysis.composition.read(compositionMode) { analysis.reports.report.composition(compositionMode) }
    }
    var concentration: Concentration? { analysis?.concentration }
    var costs: (total: CostStructure, periods: [CostStructure])? {
        guard let analysis else { return nil }
        return analysis.costs.read(fx) { analysis.reports.report.costs(fx: fx) }
    }
    private var heatKey: HeatKey { HeatKey(metric: heatMetric, fx: heatMetric == .cost ? fx : nil) }
    var heatmap: [ActivityCell] {
        guard let analysis else { return [] }
        return analysis.heatmap.read(heatKey) { analysis.reports.report.heatmap(heatMetric, fx: fx) }
    }
    var recentActivity: [ActivityCell] {
        guard let analysis else { return [] }
        return analysis.recent.read(heatKey) { analysis.reports.report.heatmap(heatMetric, fx: fx, recentDays: 350) }
    }
    var efficiency: [ModelEfficiency] {
        guard let analysis else { return [] }
        return analysis.efficiency.read(fx) { analysis.reports.report.efficiency(fx: fx) }
    }
    var migration: [PlatformPeriod] { analysis?.migration ?? [] }
    var lifecycle: [ModelLife] { analysis?.lifecycle ?? [] }

    func cumulativeSeries(allHistory: Bool = false, thirtyDays: Bool = false) async -> GrowthSeries? {
        guard let report else { return nil }
        return await Task.detached(priority: .userInitiated) { [growthMetric, fx] in
            report.cumulative(growthMetric, fx: fx, allHistory: allHistory, thirtyDays: thirtyDays)
        }.value
    }
}
