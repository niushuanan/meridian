import Foundation
import Instrument
import WorkbenchCore

extension TokenState {
    private var availableModels: [AuditModel] {
        guard let book else { return [] }
        let id = filter.client
        return book.models.filter { id == -1 || $0.client == id }
    }
    private func options(_ values: [String]) -> [String] {
        var choices = [String]()
        for value in values.sorted() where !value.isEmpty && value != choices.last { choices.append(value) }
        return choices.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    var vendors: [String] { options(availableModels.map(\.vendor)) }
    var names: [String] {
        options(availableModels.filter { vendor.isEmpty || $0.vendor == vendor }.map(\.name))
    }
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
    var rhythm: [RhythmPoint] { comparison?.rhythm(rhythmMode) ?? [] }
    var ranking: UsageRanking? { comparison?.leaderboard(rankMode, page: rankPage, size: rankExpanded ? max(7, comparison?.days.count ?? 0) : 7, selectedID: selectedRank) }
    var details: [ModelDetail] { report?.details(detailMode, metric: detailMetric, fx: fx) ?? [] }
    var composition: [Portion] { report?.composition(compositionMode) ?? [] }
    var concentration: Concentration? { report?.pareto }
    var costs: (total: CostStructure, periods: [CostStructure])? { report?.costs(fx: fx) }
    var heatmap: [ActivityCell] { report?.heatmap(heatMetric, fx: fx) ?? [] }
    var efficiency: [ModelEfficiency] { report?.efficiency(fx: fx) ?? [] }
    var migration: [PlatformPeriod] { comparison?.migration ?? [] }
    var lifecycle: [ModelLife] { report?.lifecycle ?? [] }

    func cumulativeSeries(allHistory: Bool = false, thirtyDays: Bool = false) async -> GrowthSeries? {
        guard let report else { return nil }
        return await Task.detached(priority: .userInitiated) { [growthMetric, fx] in
            report.cumulative(growthMetric, fx: fx, allHistory: allHistory, thirtyDays: thirtyDays)
        }.value
    }
}
