import SwiftUI
import MenuPanel
import WorkbenchCore

struct TokenBreakdown: View {
    @Bindable var state: TokenState
    let report: AuditReport
    let compact: Bool
    let rowHeight: CGFloat?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: compact ? 6 : 12) {
                if !compact { Text(["模型用量与成本", "客户端用量与成本", "用量排行", "活跃记录"][state.detailTab]).ui(13, .semibold) }
                InsetSeg(items: ["按模型", "按客户端", "日榜 / 周榜 / 月榜", "350 天热力图"],
                         selected: $state.detailTab, compact: compact)
                Spacer(minLength: 0)
                if state.detailTab == 0 {
                    SelectMenu(value: state.detailMode, options: [
                        .init(.summary, "区间汇总"), .init(.monthly, "按月"), .init(.daily, "按日")
                    ]) { state.detailMode = $0 }
                    SelectMenu(value: state.detailMetric, options: [
                        .init(.tokens, "按用量降序"), .init(.calls, "按调用降序"), .init(.cost, "按费用降序")
                    ]) { state.detailMetric = $0 }
                } else if state.detailTab == 2 {
                    InsetSeg(items: ["日榜", "周榜", "月榜"], selected: $state.rankMode.choiceIndex, compact: true)
                }
            }.padding(.horizontal, 14).frame(height: rowHeight == nil ? 48 : 40).ruled()
            switch state.detailTab {
            case 1: clients
            case 2: ranking
            case 3: ActivityMap(state: state).padding(16)
            default: ModelTable(state: state, rowHeight: rowHeight)
            }
        }.surfaceCard(edge: rowHeight == nil ? Theme.line : .clear)
    }

    private var clients: some View {
        VStack(spacing: 0) {
            ForEach(report.clients, id: \.id) { row in
                let id = report.platforms[row.id]
                let fraction = Double(row.sum.tokens) / Double(max(1, report.total.tokens))
                AlignedBarRow(brand: BrandLogos.client(id), title: TokenState.clientName(id),
                              caption: "\(row.sum.calls.formatted()) 次 · 占比 " + Display.percent(fraction * 100),
                              fraction: fraction, quantity: state.count(row.sum.tokens),
                              amount: Metric.cost.formatted(row.sum, fx: state.fx), height: rowHeight ?? 56)
            }
            if report.clients.isEmpty { Notice(title: "所选范围暂无客户端用量") }
        }
    }

    @ViewBuilder private var ranking: some View {
        if let board = state.ranking, let comparison = state.comparison, board.count > 0 {
            let entries = (board.page == 0 ? board.podium : []) + board.rows
            let top = board.podium.reduce(0.0) { $0 + Double($1.period.sum.tokens) }
            HStack {
                Text(state.comparisonRange + (state.rankMode == .month ? " · 各月同期" : "") + " · \(board.count) 个周期")
                Spacer()
                Text("前 \(board.podium.count) 名占 " + Display.percent(top / Double(board.rankedTokens) * 100))
                Text("共 " + state.count(board.rankedTokens))
            }.ui(11.5, .regular, Theme.control).padding(.horizontal, 14).frame(height: 30).background(Theme.inset).ruled()
            LazyVStack(spacing: 0) {
                ForEach(entries) { item in
                    rankedRow(item, board, comparison)
                    if item.id == state.selectedRank { drill(item, board.selectedDays, comparison) }
                }
            }
            if board.pages > 1 || state.rankExpanded {
                HStack(spacing: 8) {
                    if !state.rankExpanded {
                        ActionButton("上一页") { state.rankPage = board.page - 1 }.disabled(board.page == 0)
                        Text("\(board.page + 1) / \(board.pages)").ui(11.5, .medium, Theme.control)
                        ActionButton("下一页") { state.rankPage = board.page + 1 }.disabled(board.page + 1 >= board.pages)
                    }
                    ActionButton(state.rankExpanded ? "收起" : "展开全部") {
                        state.rankPage = 0
                        state.rankExpanded.toggle()
                    }
                }.frame(height: 36)
            }
        } else { Notice(title: "所选范围暂无排行") }
    }

    private func rankedRow(_ item: UsageRanking.Entry, _ board: UsageRanking, _ comparison: AuditReport) -> some View {
        let sum = item.period.sum
        let period = state.rankMode == .week ? item.start + " 至 " + String(item.end.suffix(5)) : item.period.label
        let model = item.period.models.max { $0.sum.tokens < $1.sum.tokens }.map { comparison.catalog[$0.id] }
        let brand = model.flatMap { BrandLogos.model($0.name) ?? BrandLogos.vendor($0.vendor) }
        let fraction = Double(sum.tokens) / Double(board.rankedTokens)
        return Button { state.selectedRank = item.id == state.selectedRank ? nil : item.id } label: {
            AlignedBarRow(brand: brand, title: "#\(item.rank)   \(period)",
                          caption: "\(sum.calls.formatted()) 次 · 占比 " + Display.percent(fraction * 100),
                          fraction: fraction, quantity: state.count(sum.tokens),
                          amount: Metric.cost.formatted(sum, fx: state.fx))
        }.controlID("rank-\(item.rank)").accessibilityLabel("第 \(item.rank) 名 \(period)").help("查看 \(period) 用量明细")
    }

    private func drill(_ item: UsageRanking.Entry, _ days: [Period], _ comparison: AuditReport) -> some View {
        let models = item.period.models.sorted { $0.sum.tokens > $1.sum.tokens }
        return VStack(spacing: 0) {
            HStack {
                Text("\(item.start) 至 \(item.end) · \(days.count) 天 · \(models.count) 个模型").ui(12, .medium)
                Spacer()
                ActionButton("收起明细") { state.selectedRank = nil }
            }.padding(.horizontal, 14).frame(height: 36)
            if days.count > 1 {
                StackedBarChart(buckets: days.map {
                    .init(label: String($0.label.suffix(5)), base: Double($0.sum.tokens - $0.sum.usage.output),
                          cap: Double($0.sum.usage.output))
                }, format: { state.count($0) }).padding(.horizontal, 14).padding(.vertical, 8)
            }
            ForEach(models, id: \.id) { row in
                let model = comparison.catalog[row.id]
                AlignedBarRow(brand: BrandLogos.model(model.name) ?? BrandLogos.vendor(model.vendor),
                              title: model.name, caption: "\(row.sum.calls.formatted()) 次 · " + model.vendor,
                              fraction: Double(row.sum.tokens) / Double(item.period.sum.tokens),
                              quantity: state.count(row.sum.tokens), amount: Metric.cost.formatted(row.sum, fx: state.fx), height: rowHeight ?? 56)
            }
        }.background(Theme.inset)
    }
}
