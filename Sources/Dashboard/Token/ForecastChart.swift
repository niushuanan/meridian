import Charts
import SwiftUI
import Instrument
import MenuPanel
import WorkbenchCore

struct ForecastChart: View {
    @Bindable var state: TokenState
    @Environment(\.tourShowcase) private var demo
    let report: AuditReport
    let compact: Bool
    private var mode: Int { state.forecastView }
    private var forecast: TodayForecast? { report.todayForecast }

    var body: some View {
        let buckets = mode == 0 ? history : mode == 1 ? today : []
        let range = mode == 2 && state.range != 0
            ? CumulativeRangeChart(state: state, report: report, compact: compact) : nil
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                let period = ["每日趋势", "每周趋势", "每月趋势"][state.grain]
                InsetSeg(items: [period, "今日时段", "累计走势", "增长节奏"],
                         selected: $state.forecastView, compact: compact)
                Spacer(minLength: 0)
                switch mode {
                case 0:
                    if state.range == 0 { Text(state.comparisonRange).ui(11, .regular, Theme.control) }
                    if state.metric == .total || state.metric == .fresh {
                        Legend(label: "输出", color: Theme.graphite)
                        Legend(label: state.metric == .total ? "输入含缓存" : "输入", color: Theme.graphite.opacity(0.32))
                    } else { Legend(label: state.metric.name, color: Theme.graphite) }
                    peak(buckets)
                case 1:
                    if state.range != 0 { Text("仅展示今日").ui(11, .regular, Theme.control) }
                    InsetSeg(items: ["每 3 小时", "每小时"], selected: Binding(
                        get: { state.hourly ? 1 : 0 }, set: { state.hourly = $0 == 1 }), compact: true)
                    if !compact {
                        Legend(label: "输出", color: Theme.graphite)
                        Legend(label: "输入含缓存", color: Theme.graphite.opacity(0.32))
                    }
                    if forecast?.available == true { Legend(label: "预计剩余", color: Theme.graphite.opacity(0.10)) }
                    peak(buckets)
                case 2 where range != nil: range?.legend
                case 2:
                    Legend(label: "今日已用", color: Theme.graphite)
                    if forecast?.available == true { Legend(label: "预测", color: Theme.graphite.opacity(0.32)) }
                    if forecast?.yesterdayTotal != nil { Legend(label: "昨日", color: Theme.faint) }
                    if forecast?.weekMeanTotal != nil { Legend(label: "近 7 天", color: Theme.done) }
                default:
                    InsetSeg(items: ["用量", "平台贡献", "缓存复用", "模型调用"], selected: $state.rhythmMode.choiceIndex, compact: true)
                }
            }
            if mode == 3 { Trends(state: state) }
            else if let range { range }
            else if mode == 2, let forecast { CumulativeToday(data: forecast, unit: state.unit) }
            else if buckets.isEmpty {
                Notice(title: "暂无完整的分时记录", detail: "可切回趋势查看汇总用量。").frame(height: 100)
            } else {
                StackedBarChart(buckets: buckets, format: format, externalHover: demo?.chartHover)
            }
        }.padding(.horizontal, 14).padding(.vertical, demo == nil ? 12 : 6).surfaceCard(edge: demo == nil ? Theme.line : .clear)
    }

    private func format(_ value: Double) -> String {
        if mode == 0 && state.metric == .cache { return String(format: "%.1f%%", value) }
        if mode == 0 && state.metric == .cost { return Metric.money(value, fx: state.fx) }
        return state.count(value)
    }

    private func peak(_ data: [StackedBarChart.Bucket]) -> some View {
        Text("峰值 " + format(data.map(\.total).max() ?? 0)).ui(10.5, .medium, Theme.control)
    }

    private var history: [StackedBarChart.Bucket] {
        (state.comparison ?? report).periods.map { period in
            let sum = period.sum
            let total = state.metric.value(sum) ?? 0
            // Magpie counts cache reads and writes on the prompt side of a processed-token bar.
            let tokens = state.metric == .total || state.metric == .fresh
            let input = tokens ? total - Double(sum.usage.output) : 0
            let label = period.label.count == 10 ? String(period.label.suffix(5)) : period.label
            var detail = "\(sum.calls.formatted()) 次调用 · " + Metric.cost.formatted(sum, fx: state.fx)
            if tokens {
                let name = state.metric == .total ? "输入含缓存" : "输入"
                detail = "\(name) \(format(input)) · 输出 \(format(total - input))\n" + detail
            }
            return .init(label: label, base: input, cap: total - input, detail: detail)
        }
    }

    private var today: [StackedBarChart.Bucket] {
        guard let forecast else { return [] }
        return (state.hourly ? forecast.hourly : forecast.segments).map { bucket in
            let measured = Double(bucket.actual), future = Double(bucket.predictedRemaining)
            let output = report.hourly[bucket.start..<bucket.end].reduce(0.0) { $0 + Double($1.sum.usage.output) }
            var parts = ["已用 " + state.count(measured)]
            if future > 0 { parts.append("预计剩余 +" + state.count(future)) }
            if let y = bucket.yesterday { parts.append("昨日 " + state.count(y)) }
            if let w = bucket.weekMean { parts.append("近 7 天均值 " + state.count(w)) }
            let base = max(0, measured - output)
            return .init(label: String(format: "%02d–%02d 时", bucket.start, bucket.end),
                         base: base, cap: measured - base, predicted: future, detail: parts.joined(separator: " · "))
        }
    }
}

private struct CumulativeToday: View {
    let data: TodayForecast
    let unit: TokenUnit
    @State private var cursor: TodayForecast.Point?
    private func count(_ n: Double, compact: Bool = false) -> String { Display.count(n, unit: unit, compact: compact) }
    private var anchor: (Double, Double)? {
        guard let cursor, let value = cursor.actual ?? cursor.predicted else { return nil }
        return (cursor.hour, value)
    }
    private var peak: Double {
        max(1, Double(data.predictedTotal), data.upperTotal ?? 0, data.weekMeanTotal ?? 0, data.yesterdayTotal ?? 0)
    }
    private var readout: String {
        if let point = cursor {
            let minutes = Int((point.hour * 60).rounded())
            var parts = [String(format: "%02d:%02d", minutes / 60, minutes % 60)]
            if let n = point.actual ?? point.predicted { parts.append((point.actual == nil ? "预计 " : "已用 ") + count(n)) }
            if let n = point.yesterday { parts.append("昨日 " + count(n)) }
            if let n = point.weekMean { parts.append("近 7 天均值 " + count(n)) }
            return parts.joined(separator: " · ")
        }
        var result = "今日已用 " + count(Double(data.todayActual))
        guard data.available else { return result + " · 暂无预测" }
        result += " → 全天预计 " + count(Double(data.predictedTotal))
        if let low = data.lowerTotal, let high = data.upperTotal {
            result += "（\(count(low, compact: true))–\(count(high, compact: true))）"
        } else if data.provisional { result += "（本地估算）" }
        return result
    }

    var body: some View {
        Chart {
            ForEach(data.cumulative) { point in
                if let low = point.lower, let high = point.upper {
                    AreaMark(x: .value("时间", point.hour), yStart: .value("下限", low), yEnd: .value("上限", high))
                        .interpolationMethod(.monotone).foregroundStyle(Theme.graphite.opacity(0.10))
                }
            }
            ForEach(data.cumulative) { p in
                line(p.hour, p.actual, "已用", Theme.graphite)
                line(p.hour, p.predicted, "预测", Theme.graphite, dashed: true)
                line(p.hour, p.yesterday, "昨日", Theme.faint, dashed: true)
                line(p.hour, p.weekMean, "近 7 天均值", Theme.done)
            }
            if let cursor {
                RuleMark(x: .value("查看", cursor.hour)).lineStyle(.init(lineWidth: Theme.pixel)).foregroundStyle(Theme.line)
            }
        }.chartLegend(.hidden).chartXAxis(.hidden).chartYAxis(.hidden)
            .chartYScale(domain: 0.0...peak)
            .chartXScale(domain: 0.0...24.0, range: .plotDimension(startPadding: 0, endPadding: 0))
            .chartOverlay { proxy in
                ScrubOverlay(proxy: proxy, name: "today", anchor: anchor) { hour in
                    cursor = hour.flatMap { x in data.cumulative.min { abs($0.hour - x) < abs($1.hour - x) } }
                }
            }.frame(height: 82).ruled().onChange(of: data) { cursor = nil }
        HStack { Text("00:00"); Spacer(); Text(readout); Spacer(); Text("24:00") }.ui(11, .regular, Theme.control)
    }

    @ChartContentBuilder private func line(_ x: Double, _ y: Double?, _ name: String, _ color: Color,
                                           dashed: Bool = false) -> some ChartContent {
        if let y {
            LineMark(x: .value("时间", x), y: .value(name, y), series: .value("对照", name))
                .interpolationMethod(.monotone).lineStyle(.init(lineWidth: 1.5, dash: dashed ? [4, 3] : []))
                .foregroundStyle(color)
        }
    }
}
