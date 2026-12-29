import SwiftUI
import Charts
import WorkbenchCore
import Instrument
import MenuPanel

struct CalendarDetail: View {
    @Bindable var state: TokenState
    let report: AuditReport
    @State private var series: GrowthProjection?
    @State private var milestonePage = 0
    private var expanded: Bool { state.openInsights.contains("growth") }

    private struct GrowthInput: Equatable {
        let key: GrowthProjection.Key
        let amount: Double
        let visible, expanded: Bool
    }

    private var input: GrowthInput {
        let key = GrowthProjection.Key(revision: state.analysis?.reports.closedRevision ?? 0, metric: state.growthMetric)
        return GrowthInput(key: key, amount: report.journey.last!.sum.value(key.metric.rawValue),
                           visible: state.visible, expanded: expanded)
    }

    private func formatted(_ amount: Double) -> String {
        series?.baseline.key.metric == .cost ? Metric.money(amount, fx: state.fx) : state.count(amount)
    }

    private func update(_ request: GrowthInput) async {
        guard request.visible else { return }
        if let baseline = series?.baseline, baseline.key == request.key {
            if series?.observed != request.amount { series = baseline.project(today: request.amount) }
        } else if request.expanded {
            let result = await Task.detached(priority: .userInitiated) { [report] in
                GrowthProjection.Baseline(report.journey, key: request.key).project(today: request.amount)
            }.value
            if !Task.isCancelled { series = result }
        }
    }

    var body: some View {
        let request = input
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                FoldHeader(title: "累计增长与 30 天预测", expanded: expanded) {
                    FoldMotion.toggle("growth", in: &state.openInsights)
                }
                if expanded {
                    InsetSeg(items: ["Token", "费用", "调用", "输出"], selected: $state.growthMetric.choiceIndex, compact: true)
                    Spacer(minLength: 0)
                    Text("全量历史 · 30 天预测").ui(11.5, .regular, Theme.control)
                    FoldHeader(title: "预测依据", expanded: state.showBasis) { state.showBasis.toggle() }
                } else {
                    Spacer()
                    let summary = series?.baseline.key == request.key
                        ? series?.forecast.last.map { "30 天后预计 " + formatted($0.value) } ?? waiting
                        : "展开查看 30 天预测"
                    Text(summary).ui(12, .medium, Theme.ink2)
                }
            }.padding(.horizontal, 16).frame(height: 42)
            SectionFold(expanded: expanded) {
                Hairline()
                if let series {
                    metrics(series.current, series.forecast.last)
                    Hairline()
                    GrowthCurve(series: series, milestones: state.analysis?.milestones ?? [:], unit: state.unit, format: formatted)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                    milestones
                    SectionFold(expanded: state.showBasis) {
                        Text("按上海时间统计完整日的用量，用每周规律、近期趋势和相似时段等 6 种方法回测。误差越小，权重越高。预测从当前累计值起算，包含今天预计剩余的用量。80% 区间取历史回测误差的第 10 和第 90 百分位，样本不足时按近期日均用量估算。")
                            .ui(11.5, .regular, Theme.control).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 16).padding(.bottom, 12)
                    }
                } else { Text(waiting).ui(12, .regular, Theme.control).frame(height: 286) }
            }
        }.surfaceCard().task(id: request) { await update(request) }
    }

    private var waiting: String { series == nil ? "正在计算累计走势" : "历史用量不足，暂不预测" }

    private func metrics(_ current: GrowthProjection.Point, _ future: GrowthForecast.Day?) -> some View {
        HStack(alignment: .top, spacing: 16) {
            metric("当前累计", formatted(current.value), "截至 " + LocalDay.string(current.day))
            if let future {
                let delta = future.value - current.value
                Hairline(axis: .vertical)
                metric(String(future.date.suffix(5)) + " 预计累计", formatted(future.value),
                       "80% 区间 \(formatted(future.low)) – \(formatted(future.high))")
                Hairline(axis: .vertical)
                metric("未来 30 天预计新增", "+" + formatted(delta), "日均预测 " + formatted(delta / 30), Theme.done)
            } else { Text(waiting).ui(12, .regular, Theme.control) }
        }.fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func metric(_ title: String, _ number: String, _ note: String, _ tone: Color = Theme.ink) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).ui(11.5, .medium, Theme.control)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(number).ui(18, .semibold, tone)
                    Text(note).ui(11, .regular, Theme.control)
                }.fixedSize()
                VStack(alignment: .leading, spacing: 3) {
                    Text(number).ui(18, .semibold, tone)
                    Text(note).ui(11, .regular, Theme.control)
                }.fixedSize(horizontal: false, vertical: true)
            }
        }.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    private var milestones: some View {
        HStack(spacing: 9) {
            Text("百亿里程碑").ui(12, .semibold)
            if let i = report.fastestStage {
                let best = report.milestones[i]
                Text("最快 \(best.span) 天").ui(11.5, .medium, Theme.done)
                    .help("累计至 " + state.count(best.value, compact: true) + " Token 的阶段用时")
            }
            GeometryReader { proxy in
                let limit = max(1, Int((proxy.size.width - 58) / 124))
                let pages = max(1, (report.milestones.count + limit - 1) / limit)
                let index = min(milestonePage, pages - 1)
                HStack(spacing: 4) {
                    Spacer(minLength: 0)
                    if report.milestones.isEmpty { Text("从首次使用开始累计").ui(11.5, .regular, Theme.control) }
                    ForEach(report.milestones.reversed().dropFirst(index * limit).prefix(limit), id: \.value) { item in
                        let days = item.span == 0 ? "同日" : "\(item.span) 天"
                        Text(state.count(item.value, compact: true) + " · " + days).ui(11.5, .medium, Theme.ink2)
                            .frame(width: 116).help(report.journey[item.index].label + " 达成")
                    }
                    if pages > 1 {
                        ActionButton("", icon: "chevron.left") { milestonePage = max(0, index - 1) }
                            .disabled(index == 0).accessibilityLabel("较新的里程碑")
                        ActionButton("", icon: "chevron.right") { milestonePage = min(pages - 1, index + 1) }
                            .disabled(index + 1 >= pages).accessibilityLabel("更早的里程碑")
                    }
                    Spacer(minLength: 0)
                }.frame(height: 26)
            }.frame(height: 26)
            Text("下个目标 " + state.count(report.next, compact: true)).ui(11.5, .regular, Theme.ink2)
        }.frame(height: 40).overlay(alignment: .top) { Hairline() }.padding(.horizontal, 16)
    }
}

// Historical points and future bounds share one daily scale, including the boundary at today.
private struct GrowthCurve: View {
    let series: GrowthProjection
    let milestones: [Int: (value: UInt64, index: Int, span: Int)]
    let unit: TokenUnit
    let format: (Double) -> String
    @State private var cursor = ChartCursor()

    private var today: Int { series.current.day }
    private var start: Int { series.history[0].day }
    private var end: Int { today + series.forecast.count }
    private var peak: Double { series.forecast.last?.high ?? series.current.value }

    private func anchor(_ cursor: Int?) -> (Double, Double)? {
        guard let cursor, (start...end).contains(cursor) else { return nil }
        let value = cursor <= today ? series.history[cursor - start].value : series.forecast[cursor - today - 1].value
        return (Double(cursor), value)
    }

    var body: some View {
        VStack(spacing: 8) {
            legend
            plot.frame(height: 106).ruled()
            dates
            CursorLayer(cursor: cursor) { readout($0) }
        }
    }

    private var legend: some View {
        HStack(spacing: 12) {
            Legend(label: "历史累计", color: Theme.graphite)
            if end > today {
                HStack(spacing: 4) {
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: 2))
                        path.addLine(to: CGPoint(x: 16, y: 2))
                    }.stroke(Theme.graphite, style: .init(lineWidth: 1.5, dash: [4, 3])).frame(width: 16, height: 4)
                    Text("30 天预测")
                }
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(Theme.graphite.opacity(0.12)).frame(width: 12, height: 7)
                    Text("80% 置信区间")
                }
            }
            Spacer()
            Text("纵轴 0 起步 · 峰值 " + format(peak))
        }.ui(11, .regular, Theme.control)
    }

    private var plot: some View {
        let future = series.band
        return Chart {
            AreaPlot(series.history, x: .value("日", \.day), y: .value("历史累计", \.value))
                .foregroundStyle(LinearGradient(colors: [Theme.graphite.opacity(0.08), Theme.graphite.opacity(0)],
                                                startPoint: .top, endPoint: .bottom))
            LinePlot(series.history, x: .value("日", \.day), y: .value("历史累计", \.value))
                .foregroundStyle(Theme.graphite).lineStyle(.init(lineWidth: 1.6))
            if end > today {
                AreaPlot(future, x: .value("日", \.day), yStart: .value("下限", \.low), yEnd: .value("上限", \.high))
                    .foregroundStyle(Theme.graphite.opacity(0.10))
                RuleMark(x: .value("今日", today)).lineStyle(.init(lineWidth: Theme.pixel, dash: [2, 3]))
                    .foregroundStyle(Theme.line)
                ForEach(future, id: \.day) { item in
                    LineMark(x: .value("日", item.day), y: .value("预测", item.value), series: .value("类型", "预测"))
                        .foregroundStyle(Theme.graphite).lineStyle(.init(lineWidth: 1.6, dash: [4, 3]))
                }
            }
        }.chartLegend(.hidden).chartXAxis(.hidden).chartYAxis(.hidden)
            .chartXScale(domain: start...max(start + 1, end), range: .plotDimension(startPadding: 0, endPadding: 0))
            .chartYScale(domain: 0...max(1, peak * 1.04))
            .chartOverlay { proxy in
                CursorLayer(cursor: cursor) { index in
                    let point = anchor(index)
                    ScrubOverlay(proxy: proxy, name: "growth", anchor: point, ruleX: point?.0) { x in
                        cursor.move(x.map { min(end, max(start, Int($0.rounded()))) })
                    }
                }
            }
    }

    private var dates: some View {
        GeometryReader { geo in
            let step = geo.size.width / CGFloat(max(1, end - start))
            let split = CGFloat(today - start) * step
            let horizon = geo.size.width - split
            if split >= 144 {
                Text(LocalDay.string(start)).fixedSize()
                    .frame(height: geo.size.height)
            }
            if split >= 324 && today - start > 6 {
                ForEach(1...3, id: \.self) { fraction in
                    let offset = (today - start) * fraction / 4
                    Text(LocalDay.string(start + offset)).fixedSize()
                        .position(x: CGFloat(offset) * step, y: geo.size.height / 2)
                }
            }
            Text(String(LocalDay.string(today).suffix(5)) + " 今日").ui(11, .medium)
                .fixedSize().controlID("growth-today")
                .frame(width: max(60, split), height: geo.size.height, alignment: .trailing)
            if end > today && horizon >= 40 {
                let date = LocalDay.string(end)
                Text(horizon >= 68 ? date : String(date.suffix(5))).fixedSize()
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .trailing)
            }
        }.frame(height: 14).ui(10.5, .regular, Theme.control)
    }

    private func readout(_ cursor: Int?) -> some View {
        HStack(spacing: 5) {
            if let cursor, (start...end).contains(cursor) {
                let date = LocalDay.string(cursor)
                if cursor <= today {
                    let index = cursor - start
                    let amount = series.history[index].value
                    let delta = amount - (index > 0 ? series.history[index - 1].value : 0)
                    Text(date + " · 实测累计 \(format(amount)) · 当日 +\(format(delta))").ui(11.5, .medium)
                    if let milestone = milestones[index] {
                        Text("· 达成 \(Display.count(Double(milestone.value), unit: unit, compact: true)) 里程碑（用时 \(milestone.span) 天）")
                            .ui(11.5, .medium, Theme.done)
                    }
                } else {
                    let forecast = series.forecast[cursor - today - 1]
                    Text(date + "（预测） · 预计累计 \(format(forecast.value)) · 80% 区间 \(format(forecast.low)) – \(format(forecast.high))")
                        .ui(11.5, .medium).controlID("readout-forecast")
                }
            } else {
                Text("\(LocalDay.string(start)) 至 \(LocalDay.string(today)) · 共 \(series.history.count) 天")
            }
            Spacer(minLength: 0)
            if cursor == nil { Text("悬停或按住拖动逐日查看") }
        }.ui(11, .regular, Theme.control).padding(.horizontal, 10).frame(height: 32)
            .insetWell(radius: 7).hairline(radius: 7, color: Theme.lineSoft)
    }
}
