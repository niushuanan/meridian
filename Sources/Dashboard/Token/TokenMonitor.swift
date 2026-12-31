import SwiftUI
import MenuPanel
import Instrument
import WorkbenchCore

struct TokenMonitor: View {
    @Bindable var state: TokenState
    @Environment(Workspace.self) private var model
    @State private var rateOpen = false
    @State private var filterHover = false
    @State private var filterOriginX: CGFloat = 0
    @State private var input = ""
    @Environment(\.accessibilityReduceMotion) private var reduced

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
            @Bindable var workspace = model
            VStack(spacing: 0) {
                PageHeader(page: .token) { tight in
                    InsetSeg(items: ["Token 统计", "开发效能"], selected: $workspace.overviewTab, compact: tight)
                    Spacer(minLength: 0)
                    let development = model.overviewTab == 1
                    ActionButton("", icon: "arrow.clockwise", spinning: development && model.efficiency.refreshing) {
                        if development { model.efficiency.refresh(model, force: true) }
                        else { state.refresh(force: true) }
                    }.controlID("overview-refresh").accessibilityLabel("刷新").help("刷新当前页")
                }
                if model.overviewTab == 0 {
                    toolbar(compact: compact)
                        .frame(maxWidth: Theme.maxPageWidth).padding(.horizontal, 24).padding(.top, 14)
                    content(compact: compact, width: size.size.width)
                } else {
                    DevelopmentOverview(state: model.efficiency, compact: compact)
                }
            }
            .coordinateSpace(name: "token-page")
            .onChange(of: state.filtersOpen) { _, open in
                if !open { rateOpen = false }
            }
        }
    }

    private func content(compact: Bool, width: CGFloat) -> some View {
        let panelX = max(16, min(filterOriginX, width - TokenFilterPanel.width - 16))
        return ZStack(alignment: .topLeading) {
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
            } else if state.failure.isEmpty {
                Notice(title: "正在读取本机账本")
            } else {
                Notice(title: state.failure)
            }
            if state.filtersOpen {
                Color.black.opacity(0.001).contentShape(Rectangle())
                    .onTapGesture {
                        state.filtersOpen = false
                        rateOpen = false
                    }
                    .accessibilityHidden(true)
                TokenFilterPanel(state: state, rateOpen: $rateOpen, input: $input,
                                 hasConditions: !conditions.isEmpty)
                    .padding(.leading, panelX).padding(.top, 6)
                    .transition(reduced ? .identity : .opacity)
            }
        }
        .animation(reduced ? nil : .easeOut(duration: 0.14), value: state.filtersOpen)
        .overlay(alignment: .bottom) {
            if state.report != nil && !state.failure.isEmpty {
                FloatingToast(text: state.failure, tone: Theme.waiting) {
                    ActionButton("重试", kind: .outline, height: 24) { state.refresh(force: true) }
                }.padding(.bottom, 18)
            }
        }
    }

    private func toolbar(compact: Bool) -> some View {
        HStack(spacing: compact ? 8 : 12) {
            InsetSeg(items: ["今天", "7 天", "30 天", "全部"], selected: $state.range, compact: compact)
            let suffix = conditions.isEmpty ? "" : " \(conditions.count)"
            Button {
                state.filtersOpen.toggle()
                rateOpen = false
            } label: {
                HStack(spacing: 5) {
                    Text("筛选" + suffix).ui(12, .medium, state.filtersOpen || filterHover ? Theme.ink : Theme.control)
                    Image(systemName: state.filtersOpen ? "chevron.up" : "chevron.down").ui(9.5, .semibold, Theme.control)
                }.padding(.horizontal, 8).frame(height: 28).fixedSize()
                    .insetWell(radius: Theme.rowRadius, color: state.filtersOpen ? Theme.selection : filterHover ? Theme.pill : .clear)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).focusEffectDisabled().onHover { filterHover = $0 }
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("token-page")).minX } action: {
                    filterOriginX = $0
                }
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
        }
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
}
