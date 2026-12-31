import Foundation
import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

extension Metric {
    var name: String { ["处理总量", "非缓存用量", "缓存命中率", "次调用", "API 等价成本"][rawValue] }
    func value(_ amount: Amount) -> Double? {
        switch self {
        case .total: Double(amount.tokens)
        case .fresh: Double(amount.fresh)
        case .cache: amount.hitRate.map { $0 * 100 }
        case .calls: Double(amount.calls)
        case .cost: amount.missing > 0 && amount.missing == amount.tokens ? nil : amount.cost
        }
    }
    func formatted(_ amount: Amount, fx: Double?, unit: TokenUnit = .million) -> String {
        guard let value = value(amount) else { return "—" }
        switch self {
        case .cache: return String(format: "%.1f%%", value)
        case .calls: return amount.calls.formatted(.number.locale(Locale(identifier: "en_US")))
        case .cost: return Self.money(value, fx: fx)
        default: return Display.count(value, unit: unit)
        }
    }
    static func money(_ value: Double, fx: Double?, precision: Int = 2) -> String {
        let number = (value * (fx ?? 1)).formatted(.number.locale(Locale(identifier: "en_US"))
            .precision(.fractionLength(precision)))
        return (fx == nil ? "$" : "¥") + number
    }
}

@Observable @MainActor final class TokenState {
    private let root: URL?
    private let preferences: UserDefaults?
    let feed: LedgerFeed
    var usage: UsageConfig {
        didSet {
            guard usage != oldValue else { return }
            book = nil
            analysis = nil
            refresh(force: true)
        }
    }
    @ObservationIgnored private var loading = false
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    @ObservationIgnored private var dirty = true
    @ObservationIgnored private var forceNext = false
    @ObservationIgnored private var lastRead = Date.distantPast
    private(set) var visible = true
    private(set) var book: LedgerAnalytics?
    private(set) var analysis: TokenAnalysis?
    var report: AuditReport? { analysis?.reports.report }
    var daily: AuditReport? { analysis?.reports.daily }
    var comparison: AuditReport? { analysis?.reports.comparison }
    var generation: Int { analysis?.generation ?? 0 }
    var comparisonRange: String { range == 0 ? (grain == 0 ? "近 30 天" : "全部记录") : rangeName }
    var forecast: ((Message) -> Void)?
    var failure = ""
    private struct Filters: Equatable {
        var range = 0, grain = 0
        var client = "", model = "", vendor = "", query = ""
    }
    private var filters = Filters() {
        didSet { if filters != oldValue { update() } }
    }
    var range: Int { get { filters.range } set { filters.range = newValue } }
    var grain: Int { get { filters.grain } set { filters.grain = newValue } }
    var client: String { get { filters.client } set { filters.client = newValue } }
    var model: String { get { filters.model } set { filters.model = newValue } }
    var vendor: String { get { filters.vendor } set { filters.vendor = newValue } }
    var query: String { get { filters.query } set { filters.query = newValue } }
    var filtersOpen = false
    var openInsights = ["growth"]
    var showBasis = false
    var forecastView = 0
    var hourly = false
    var detailTab = 0
    var structureTab = 0
    var lifecycleTab = 0
    var rhythmMode: RhythmMode = .usage
    var rankMode: RankMode = .day { didSet { rankPage = 0; selectedRank = nil; rankExpanded = false } }
    var rankPage = 0 { didSet { if oldValue != rankPage { selectedRank = nil } } }
    var selectedRank: String?
    var detailMode: DetailMode = .summary { didSet { detailsPage = 0; detailsExpanded = false } }
    var detailMetric: DetailMetric = .tokens { didSet { detailsPage = 0 } }
    var compositionMode: CompositionMode = .platforms
    var growthMetric: GrowthMetric = .tokens
    var heatMetric: HeatMetric = .tokens
    var position = ScrollPosition(edge: .top)
    var metric: Metric = .total
    var detailsPage = 0
    var detailsExpanded = false
    var rankExpanded = false
    var fx: Double?
    var unit: TokenUnit {
        didSet {
            guard oldValue != unit else { return }
            preferences?.set(unit.rawValue, forKey: Display.unitKey)
            var message = Message(.batch)
            message.unit = unit.rawValue
            forecast?(message)
        }
    }
    var rangeName: String { ["今日", "7 天", "30 天", "全部"][range] }
    func count(_ value: Double, compact: Bool = false) -> String {
        Display.count(value, unit: unit, compact: compact)
    }
    func count(_ value: UInt64, compact: Bool = false) -> String {
        Display.count(Double(value), unit: unit, compact: compact)
    }
    func selectMetric(_ choice: Metric) {
        metric = choice
        if range == 0 || forecastView != 2 { forecastView = 0 }
        rhythmMode = .usage
    }

    func totalCaption(_ report: AuditReport, compact: Bool) -> String {
        if range != 0 {
            let average = Double(report.total.tokens) / Double(max(1, report.days.count))
            return "含缓存 · \(report.active) 天有用量 · 日均 \(count(average, compact: compact))"
        }
        guard let data = report.todayForecast, data.available else {
            return report.total.partial > 0 ? "含缓存 · 部分模型未知" : "含缓存 · \(report.active) 天有用量"
        }
        let rest = compact ? "" : " · 剩 +" + count(data.predictedRemaining)
        return "今日预计 " + count(data.predictedTotal) + rest
    }
    var filter: AuditFilter { selection(in: book) }

    private func selection(in book: LedgerAnalytics?) -> AuditFilter {
        var filter = AuditFilter()
        filter.range = [0, 1, 2, 4][range]
        filter.grain = grain
        filter.query = query
        filter.vendor = vendor
        filter.client = book?.clients.firstIndex(of: client) ?? -1
        if !model.isEmpty { filter.modelNames = [model] }
        return filter
    }
    var stamp: String {
        guard let book else { return "" }
        guard let date = [book.observedAt, book.nativeDate].compactMap({ $0 }).max() else { return "数据时间未知" }
        let format = Display.date(date, "yyyy-MM-dd") == LocalDay.string(book.today) ? "HH:mm" : "MM/dd HH:mm"
        return "截至 " + Display.date(date, format) + " · \(book.clients.count) 客户端"
    }
    var time: String {
        guard let book else { return "" }
        let sources = book.sources.values
        let info: String
        if sources.contains(where: { $0.hasPrefix("DSH 实时") }) { info = "DSH 实时" }
        else if sources.contains(where: { $0.hasPrefix("DSH 本地快照") }) { info = "DSH 本地快照" }
        else { info = "\(book.sources.count) 个客户端已同步" }
        return stamp + " · " + info
    }
    var sources: String {
        guard let book else { return "" }
        let native = book.nativeDate.map { Display.date($0, "MM/dd HH:mm") } ?? "—"
        let extra = book.observedAt.map { Display.date($0, "MM/dd HH:mm") } ?? "—"
        let baseline = usage.sources.contains("dsh") ? "DSH 基线 \(extra)" : "本机账本"
        return (["上海时间 · 最新增量 \(native) · \(baseline)"] + book.clients.map {
            Self.clientName($0) + " · " + (book.sources[$0] ?? "今日尚未同步")
        }).joined(separator: "\n")
    }

    init(root: URL?, profile: URL?, usage: UsageConfig, preferences: UserDefaults? = nil) {
        self.root = root
        self.usage = usage
        feed = LedgerFeed(base: profile ?? home)
        self.preferences = preferences
        self.unit = preferences.map(Display.savedUnit) ?? .million
    }

    func setVisible(_ active: Bool) {
        if visible != active { visible = active }
        if active {
            schedule(immediately: dirty)
        } else {
            scheduled?.cancel()
            scheduled = nil
        }
    }

    func batch() {
        guard !dirty else { return }
        dirty = true
        schedule()
    }

    func refresh(force: Bool = false) {
        dirty = true
        forceNext = forceNext || force
        schedule(immediately: true)
    }

    // One wake-up covers both the trailing batch and the once-a-minute time refresh.
    private func schedule(immediately: Bool = false) {
        guard visible, !loading, root != nil else { return }
        scheduled?.cancel()
        let delay = immediately || forceNext ? 0 : lastRead.timeIntervalSinceNow + (dirty ? 5 : 60)
        scheduled = Task { [weak self] in
            if delay > 0 {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            await self?.load()
        }
    }

    func load(force: Bool = false) async {
        guard let root else { return }
        guard visible, !loading else { refresh(force: force); return }
        scheduled = nil
        loading = true
        dirty = false
        lastRead = Date()
        let forced = force || forceNext
        forceNext = false
        defer {
            loading = false
            schedule()
        }
        do {
            let data = try await feed.load(root: root, force: forced)
            var selection = self.selection(in: data)
            var daily: AuditReport?
            while visible && !Task.isCancelled && !forceNext {
                let previous = analysis?.reports
                let reports = await Task.detached(priority: .userInitiated) { [selection, daily] in
                    TokenReports(data, selection, daily: daily, previous: previous)
                }.value
                guard visible, !Task.isCancelled, !forceNext else { break }
                // A filter can change while the ledger or its comparison is being read.
                selection = self.selection(in: data)
                if reports.filter == selection {
                    install(data, reports)
                    return
                }
                daily = reports.daily
            }
            dirty = true
        } catch {
            if visible { failure = "账本暂时不可读，稍后可重新同步。" }
            else { dirty = true }
        }
    }

    // The panel can ask for a forecast while another page is open. Keep the UI snapshot untouched.
    func refreshMenu(automatic: Bool = false) {
        if visible {
            if automatic { batch() } else { refresh() }
            return
        }
        dirty = true
        guard let root, let forecast else { return }
        Task { [usage] in
            guard let data = try? await feed.load(root: root), !visible else { return }
            let message = await Task.detached(priority: .utility) { Self.menuMessage(data) }.value
            if !visible && usage == self.usage { forecast(message) }
        }
    }

    func install(_ data: LedgerAnalytics, dailyReport: AuditReport? = nil) {
        install(data, TokenReports(data, selection(in: data), daily: dailyReport, previous: analysis?.reports))
    }

    private func install(_ data: LedgerAnalytics, _ reports: TokenReports) {
        book = data
        failure = ""
        analysis = TokenAnalysis(reports, generation: generation + 1)
        forecast?(Self.menuMessage(data, today: reports.daily, unit: unit))
    }

    nonisolated static func menuMessage(_ book: LedgerAnalytics, today: AuditReport? = nil, unit: TokenUnit? = nil) -> Message {
        let report = today ?? AuditReport(book, TokenReports.today)
        var message = Message(.batch, sequence: book.sequence)
        let usage = report.total.usage
        message.totals = .init(day: LocalDay.string(book.today), today: report.total.tokens, cached: usage.cache + usage.write)
        message.forecast = report.todayForecast?.available == true ? report.remaining : []
        message.cost = Metric.cost.value(report.total)
        message.unit = unit?.rawValue
        return message
    }

    func reset() {
        position.scrollTo(edge: .top)
        filtersOpen = false
        openInsights = ["growth"]
        showBasis = false
        filters = Filters()
        fx = nil
        forecastView = 0
        rhythmMode = .usage
        rankMode = .day
        detailMode = .summary
        detailMetric = .tokens
        compositionMode = .platforms
        growthMetric = .tokens
        heatMetric = .tokens
        metric = .total
        detailTab = 0
        structureTab = 0
        lifecycleTab = 0
        hourly = false
        detailsExpanded = false
        detailsPage = 0
    }
    func showBill(range: Int) {
        clearFilters(range: range)
        position.scrollTo(edge: .top)
        selectMetric(.cost)
    }
    func clearFilters(range selected: Int? = nil) {
        filters = Filters(range: selected ?? range)
        fx = nil
    }

    func chooseClient(_ value: String) { choose(client: value, vendor: vendor) }
    func chooseVendor(_ value: String) { choose(client: client, vendor: value) }

    private func choose(client: String, vendor: String) {
        let index = book?.clients.firstIndex(of: client) ?? -1
        let models = (book?.models ?? []).lazy.filter { index < 0 || $0.client == index }
        var next = filters
        next.client = client
        next.vendor = vendor.isEmpty || models.contains { $0.vendor == vendor } ? vendor : ""
        if !next.model.isEmpty && !models.contains(where: {
            $0.name == next.model && (next.vendor.isEmpty || $0.vendor == next.vendor)
        }) { next.model = "" }
        filters = next
    }

    // Direct filter changes remain synchronous for selections and drill-down.
    private func update() {
        guard let book else { return }
        rankPage = 0
        selectedRank = nil
        detailsPage = 0
        let reports = TokenReports(book, filter, daily: daily, previous: analysis?.reports)
        analysis = TokenAnalysis(reports, generation: generation + 1)
    }

    static func clientName(_ key: String) -> String {
        ["codex": "Codex", "dsh": "DeepSeek Harness", "zcode": "Z Code", "workbuddy": "WorkBuddy",
         "antigravity-extension": "Antigravity", "antigravity-cli": "Antigravity CLI",
         "opencode": "OpenCode", "claude": "Claude Code"][key] ?? key
    }
}
