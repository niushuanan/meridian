import SwiftUI
import Instrument
import MenuPanel
import WorkbenchCore

struct TokenLenses: View {
    @Bindable var state: TokenState
    let report: AuditReport
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CalendarDetail(state: state, report: report)
            module("structure", "用量结构与帕累托", "客户端 · 厂商 · Token 类型 · 80/20 集中度", structureSummary,
                   tabs: ["用量构成", "帕累托集中度"], selected: $state.structureTab) {
                if state.structureTab == 0 { composition } else { pareto }
            }
            module("cost", "成本结构与缓存收益", "输入 · 输出 · 缓存读写分项账单", costSummary) { costs }
            module("lifecycle", "份额迁移与模型生命周期", "平台份额趋势 · 单次均值与缓存效率",
                   "活跃 \(report.models.count) 个模型 · " + platform,
                   tabs: ["平台份额迁移", "模型生命周期与效率"], selected: $state.lifecycleTab) {
                if state.lifecycleTab == 0 { MigrationView(state: state).padding(16) }
                else { EfficiencyView(state: state) }
            }
        }
    }

    private var platform: String {
        guard let row = report.clients.first, report.total.tokens > 0 else { return "暂无平台用量" }
        return TokenState.clientName(report.platforms[row.id]) + " 占 " +
            Display.percent(Double(row.sum.tokens) * 100 / Double(report.total.tokens))
    }

    private var structureSummary: String {
        guard let data = state.concentration, let n = data.crossing80 else { return "所选范围暂无用量" }
        return "前 \(n) 个模型占 \(Display.percent(data.share(ofTop: n) * 100)) · " + platform
    }

    private var costSummary: String {
        let billed = Metric.cost.formatted(report.total, fx: state.fx)
        return "标价 \(billed) · 缓存省 " + Metric.money(report.total.savings, fx: state.fx, precision: 0)
    }

    private func module<Content: View>(_ id: String, _ title: String, _ caption: String, _ summary: String,
                                      tabs: [String] = [], selected: Binding<Int>? = nil,
                                      @ViewBuilder content: @escaping () -> Content) -> some View {
        let expanded = state.openInsights.contains(id)
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                FoldHeader(title: title, expanded: expanded) { FoldMotion.toggle(id, in: &state.openInsights) }
                if expanded, let selected {
                    InsetSeg(items: tabs, selected: selected, compact: true)
                } else if !compact {
                    Text(caption).ui(11.5, .regular, Theme.control)
                }
                Spacer(minLength: 0)
                if !expanded { Text(summary).ui(12, .medium, Theme.ink2) }
            }.padding(.horizontal, 16).frame(minHeight: 44)
            SectionFold(expanded: expanded) {
                Hairline()
                content()
            }
        }.surfaceCard()
    }

    private var composition: some View {
        let rows = state.composition
        return VStack(spacing: 0) {
            HStack {
                InsetSeg(items: ["客户端", "厂商", "Token 类型"], selected: $state.compositionMode.choiceIndex, compact: true)
                Spacer()
                Text("Token 及占比").ui(11.5, .regular, Theme.control)
            }.padding(.horizontal, 14).frame(height: 42).ruled()
            ForEach(rows.indices, id: \.self) { i in
                let row = rows[i]
                let brand: BrandLogos? = switch state.compositionMode {
                case .platforms: BrandLogos.client(row.label)
                case .vendors: BrandLogos.vendorMark(row.label)
                case .tokenTypes: nil
                }
                AlignedBarRow(brand: brand,
                              title: compositionTitle(row.label), caption: "",
                              fraction: row.share, quantity: state.count(row.tokens),
                              amount: Display.percent(row.share * 100), tone: Theme.ink2)
            }
            if rows.isEmpty { Notice(title: "所选范围暂无用量") }
        }
    }

    private func compositionTitle(_ label: String) -> String {
        if state.compositionMode == .platforms { return TokenState.clientName(label) }
        guard state.compositionMode == .tokenTypes else { return label }
        return switch label {
        case "input": "输入"
        case "output": "输出"
        case "cacheRead": "缓存读取"
        case "cacheWrite": "缓存写入"
        default: label
        }
    }

    @ViewBuilder private var pareto: some View {
        if let data = state.concentration, let crossing = data.crossing80 {
            HStack {
                Text("前 \(crossing) 个模型占用量的 80% 以上")
                Spacer()
                Text("前 20% 模型占 \(Display.percent(data.topFifthShare * 100))")
            }.ui(12, .medium, Theme.ink2).padding(.horizontal, 14).frame(height: 40).ruled()
            let catalog = state.book?.models ?? []
            ForEach(data.items.indices, id: \.self) { i in
                let row = data.items[i]
                let vendor = catalog.first { $0.name == row.name }?.vendor ?? ""
                AlignedBarRow(brand: BrandLogos.modelMark(row.name, vendor: vendor), title: row.name,
                              caption: "单项占比 " + Display.percent(row.share * 100), fraction: row.cumulative,
                              quantity: state.count(row.tokens), amount: "累计 " + Display.percent(row.cumulative * 100),
                              tone: i + 1 == crossing ? Theme.done : Theme.ink2)
            }
        } else { Notice(title: "所选范围暂无模型记录") }
    }

    private func money(_ value: Double) -> String {
        Metric.money(value, fx: state.fx == nil ? nil : 1)
    }

    @ViewBuilder private var costs: some View {
        if let costs = state.costs {
            let total = costs.total
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("标价 \(money(total.billed))").ui(13, .semibold)
                    Text("缓存节省 \(money(total.saved))").ui(12, .medium, Theme.done)
                    Spacer()
                    if total.unallocatedTokens > 0 {
                        Text("\(state.count(total.unallocatedTokens)) Token 无分项价格")
                            .ui(11.5, .regular, Theme.control)
                    }
                }.frame(height: 40)
                costRow(["周期", "输入", "输出", "缓存读取", "缓存写入", "标价", "缓存节省"], heading: true)
                let periods = costs.periods.count > 1 ? Array(costs.periods.reversed()) : []
                LazyVStack(spacing: 0) {
                    costRow(total)
                    ForEach(periods, id: \.label) { costRow($0) }
                }
            }.padding(.horizontal, 14).padding(.bottom, 10)
        }
    }

    private func costRow(_ row: CostStructure) -> some View {
        costRow([row.label] + [row.input, row.output, row.cacheRead, row.cacheWrite, row.billed, row.saved].map(money))
    }

    private func costRow(_ columns: [String], heading: Bool = false) -> some View {
        HStack(spacing: 4) {
            ForEach(columns.indices, id: \.self) { i in
                Text(columns[i]).ui(heading ? 11 : 12, .regular, heading ? Theme.control : i == 6 ? Theme.done : Theme.ink2)
                    .frame(maxWidth: .infinity, alignment: i == 0 ? .leading : .trailing)
            }
        }.frame(minHeight: 32).ruled()
    }
}
