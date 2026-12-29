import SwiftUI
import MenuPanel
import Instrument
import WorkbenchCore

struct TokenMonitor: View {
    @Bindable var state: TokenState
    @State private var rateOpen = false
    @State private var filterHover = false
    @State private var input = ""

    private var clients: [SelectOption<String>] {
        [SelectOption("", "全部客户端")] + (state.book?.clients ?? []).map {
            SelectOption($0, TokenState.clientName($0), brand: BrandLogos.client($0))
        }
    }

    private var models: [SelectOption<String>] {
        let catalog = state.book?.models ?? []
        return [SelectOption("", "全部模型")] + state.names.map { name in
            var item = SelectOption(name, name, brand: BrandLogos.model(name))
            item.matches = catalog.first { $0.name == name }?.matches
            return item
        }
    }

    private var conditions: [String] {
        var values = [String]()
        if state.grain != 0 { values.append(state.grain == 1 ? "每周" : "每月") }
        if !state.client.isEmpty { values.append(TokenState.clientName(state.client)) }
        values += [state.vendor, state.model, state.query].filter { !$0.isEmpty }
        if state.fx != nil { values.append("CNY") }
        return values
    }

    var body: some View {
        GeometryReader { size in
            let compact = size.size.width < 910
            VStack(spacing: 0) {
                header(compact)
                if state.filtersOpen {
                    filters(compact)
                    if rateOpen { rateEditor }
                }
                if !state.failure.isEmpty {
                    HStack {
                        Text(state.failure).ui(12, .regular, Theme.waiting)
                        Spacer()
                        ActionButton("重试") { state.refresh(force: true) }
                    }.padding(.horizontal, 24).frame(height: 40).ruled()
                }
                if let report = state.report {
                    ScrollView {
                        VStack(spacing: 10) {
                            stats(report, compact).id("metrics")
                            ForecastChart(state: state, report: report, compact: compact).id("forecast")
                            TokenBreakdown(state: state, report: report, compact: compact).id("ranking")
                            TokenLenses(state: state, report: report, compact: compact).id("lenses")
                        }.scrollTargetLayout().frame(maxWidth: Theme.maxPageWidth)
                            .padding(.horizontal, 24).padding(.vertical, 16).frame(maxWidth: .infinity)
                    }.scrollPosition($state.position).scrollBounceBehavior(.basedOnSize)
                } else if state.failure.isEmpty { Notice(title: "正在读取本机账本") }
            }
        }
    }

    private func header(_ compact: Bool) -> some View {
        HStack(spacing: compact ? 8 : 16) {
            Text(Page.token.title).ui(14, .semibold).fixedSize().allowsHitTesting(false)
            InsetSeg(items: ["今天", "7 天", "30 天", "全部"], selected: $state.range, compact: compact)
            let suffix = conditions.isEmpty ? "" : " \(conditions.count)"
            Button {
                state.filtersOpen.toggle()
                rateOpen = false
            } label: {
                HStack(spacing: 5) {
                    Text("筛选" + suffix).ui(12, .medium, filterHover ? Theme.ink : Theme.control)
                    Image(systemName: state.filtersOpen ? "chevron.up" : "chevron.down").ui(9.5, .semibold, Theme.control)
                }.padding(.horizontal, 7).frame(height: 28).fixedSize()
                    .insetWell(radius: Theme.segRadius, color: filterHover ? Theme.pill : .clear).contentShape(Rectangle())
            }.buttonStyle(.plain).focusEffectDisabled().onHover { filterHover = $0 }
                .accessibilityLabel("筛选").controlID("token-filters")
                .help(conditions.isEmpty ? "粒度、客户端、厂商、模型和币种" : conditions.joined(separator: " · "))
            InsetSeg(items: TokenUnit.allCases.map(\.label), selected: $state.unit.choiceIndex, compact: true)
                .controlID("token-unit")
                .help("切换 Token 单位：百万 (M) 或中文 (万/亿)")
            Spacer(minLength: 0)
            if let report = state.report {
                let cost = Metric.cost.formatted(report.total, fx: state.fx)
                HStack(spacing: 6) {
                    Button { state.selectMetric(.cost) } label: {
                        Text(cost == "—" ? "未计价" : "≈" + cost).ui(15, .semibold)
                    }.buttonStyle(.plain).focusEffectDisabled().disabled(cost == "—")
                        .controlLabel("API 等价成本").help("查看费用走势")
                    let title = report.total.missing > 0 ? "部分标价" : "标价"
                    Text("\(title) · \(report.clients.count) 客户端").ui(12, .regular, Theme.control)
                }.fixedSize().help(state.time + "\n" + state.sources + "\n\(report.total.missing.formatted()) Token 未计价")
            }
        }.frame(height: 34).pageHeader()
    }

    private func filters(_ compact: Bool) -> some View {
        HStack(spacing: compact ? 4 : 12) {
            InsetSeg(items: ["每日", "每周", "每月"], selected: $state.grain, compact: true)
                .controlID("token-grain")
            SelectMenu(value: state.client, options: clients, maxWidth: 166,
                       choose: state.chooseClient).controlID("token-client")
            SelectMenu(value: state.vendor, options: [SelectOption("", "全部厂商")] +
                       state.vendors.map { SelectOption($0, $0, brand: BrandLogos.vendor($0)) },
                       maxWidth: 154, choose: state.chooseVendor).controlID("token-vendor")
            SelectMenu(value: state.model, options: models, maxWidth: compact ? 244 : 264) {
                state.model = $0
            }.controlID("token-model")
            Spacer(minLength: 0)
            InsetSeg(items: ["USD", "CNY"], selected: Binding(
                get: { state.fx == nil && !rateOpen ? 0 : 1 },
                set: { unit in
                    rateOpen = unit == 1
                    if !rateOpen { state.fx = nil }
                    input = state.fx.map { String($0) } ?? input
                }), compact: true).help("选择币种与美元汇率")
            ActionButton("重置") { state.clearFilters(); rateOpen = false; input = "" }
        }.frame(maxWidth: Theme.maxPageWidth).padding(.horizontal, 24)
            .frame(maxWidth: .infinity, minHeight: 44).background(Theme.inset).ruled()
    }

    private func stats(_ report: AuditReport, _ compact: Bool) -> some View {
        let sum = report.total
        let usage = sum.usage
        let forecast = state.totalCaption(report, compact: compact)
        var detail = "\(sum.tokens.formatted()) Token\n" + state.sources
        if state.range == 0, let data = report.todayForecast, data.available {
            if let low = data.lowerTotal, let high = data.upperTotal {
                detail += "\n今日预测区间 \(state.count(low)) – \(state.count(high)) Token"
            }
            if let calls = report.prediction?.calls?.total, let cost = report.prediction?.cost?.total {
                detail += "\n预计 \(Int(calls.rounded()).formatted()) 次调用 · " + Metric.money(cost, fx: state.fx)
            }
        }
        let savings = sum.savings > 0 ? "省 " + Metric.money(sum.savings, fx: state.fx, precision: 0) : "缓存读取 / 全部输入"
        let average = sum.calls == 0 ? "暂无调用明细" : "均值 " + state.count(sum.average) + " / 次"
        func item(_ metric: Metric, _ caption: String, _ help: String, _ color: Color = Theme.control) -> StatsStrip.Item {
            .init(value: metric.formatted(sum, fx: state.fx, unit: state.unit), label: metric.name, caption: caption, detail: help, tone: color)
        }
        let items = [
            item(.total, forecast, detail),
            item(.fresh, "入 \(state.count(usage.input, compact: compact)) · 出 \(state.count(usage.output, compact: compact))",
                 "输入 \(usage.input.formatted()) · 输出 \(usage.output.formatted())"),
            item(.cache, savings, "缓存读取占全部输入的比例。节省金额只计算有单价的缓存读取。", sum.savings > 0 ? Theme.done : Theme.control),
            item(.calls, average, "\(sum.calls.formatted()) 次调用")
        ]
        return StatsStrip(items: items, selected: Binding(get: { state.metric.rawValue }, set: { index in
            state.selectMetric(Metric.allCases[index])
        }))
    }

    private var rateEditor: some View {
        HStack(spacing: 10) {
            Text("仅换算本次显示金额").ui(12, .regular, Theme.control)
            Spacer()
            Text("1 美元 =")
            WorkbenchTextField("汇率", text: $input, icon: nil, focusOnAppear: true,
                               submit: applyRate, cancel: { rateOpen = false }).frame(width: 96)
            Text("元人民币")
            ActionButton("取消") { rateOpen = false }
            ActionButton("应用汇率", kind: .primary, action: applyRate)
                .disabled(Double(input).map { !$0.isFinite || $0 <= 0 } ?? true)
        }.frame(maxWidth: Theme.maxPageWidth).padding(.horizontal, 24).frame(height: 46).ruled()
    }
    private func applyRate() {
        guard let rate = Double(input), rate.isFinite, rate > 0 else { return }
        state.fx = rate
        rateOpen = false
    }
}
