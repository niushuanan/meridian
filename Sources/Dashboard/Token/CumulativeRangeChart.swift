import Charts
import SwiftUI
import MenuPanel
import WorkbenchCore

struct CumulativeRangeChart: View {
    let data: WindowCumulative
    let days, grain: Int
    let compact, all, cny: Bool
    let metric: Metric
    let unit: TokenUnit
    @State private var hover: Int?

    init(state: TokenState, report: AuditReport, compact: Bool) {
        self.compact = compact
        days = report.days.count
        all = state.range == 3
        grain = state.grain
        metric = state.metric
        unit = state.unit
        cny = state.fx != nil
        data = report.windowCumulative(metric: metric.rawValue, fx: state.fx, grain: grain, includePrior: !all)
    }

    private var period: String { all ? "全部" : "近 \(days) 天" }
    private var reference: String { data.hasPrior ? "前 \(days) 天" : "日均速率" }
    private var label: String {
        switch metric {
        case .total: period + "累计"
        case .fresh: period + "非缓存用量"
        case .cache: period + "缓存读取"
        case .calls: period + "调用次数"
        case .cost: period + "等价费用"
        }
    }

    private func format(_ value: Double) -> String {
        switch metric {
        case .cost: Metric.money(value, fx: cny ? 1 : nil)
        case .calls: Int(value.rounded()).formatted(.number.locale(Locale(identifier: "en_US"))) + " 次"
        default: Display.count(value, unit: unit)
        }
    }

    var legend: some View {
        HStack(spacing: compact ? 7 : 12) {
            Legend(label: label, color: Theme.graphite)
            if !all {
                HStack(spacing: 4) {
                    Path { p in p.move(to: CGPoint(x: 0, y: 2)); p.addLine(to: CGPoint(x: 13, y: 2)) }
                        .stroke(Theme.faint, style: .init(lineWidth: 1.25, dash: [4, 3])).frame(width: 13, height: 4)
                    Text(reference).ui(11, .regular, Theme.control)
                }
            }
            Text("累计 " + format(data.total)).ui(11.5, .semibold)
        }.fixedSize()
    }

    private var cursor: WindowCumulative.Point? {
        guard let hover, data.points.indices.contains(hover) else { return nil }
        return data.points[hover]
    }

    var body: some View {
        let last = data.points.count - 1
        let first = min(0, last - 1)
        Chart {
            if !all && !data.hasPrior {
                line(first, 0, true)
                line(last, data.total, true)
            }
            if first < 0 { line(first, 0, false) }
            ForEach(data.points) { point in
                AreaMark(x: .value("日期", point.id), y: .value("累计", point.cumulative))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(LinearGradient(colors: [Theme.graphite.opacity(0.09), Theme.graphite.opacity(0)],
                                                    startPoint: .top, endPoint: .bottom))
                if let prior = point.prior { line(point.id, prior, true) }
                line(point.id, point.cumulative, false)
            }
            if let cursor {
                RuleMark(x: .value("查看", cursor.id)).lineStyle(.init(lineWidth: Theme.pixel)).foregroundStyle(Theme.line)
            }
        }.chartLegend(.hidden).chartXAxis(.hidden).chartYAxis(.hidden)
            .chartYScale(domain: 0 ... max(1, data.total, data.priorTotal) * 1.08)
            .chartXScale(domain: first ... last, range: .plotDimension(startPadding: 0, endPadding: 0))
            .chartOverlay { proxy in
                ScrubOverlay(proxy: proxy, name: "range", anchor: cursor.map { (Double($0.id), $0.cumulative) }) {
                    hover = ChartScrub.nearest($0, count: data.points.count)
                }
            }.frame(height: 88).ruled()
        let spansYears = data.points.first?.label.prefix(4) != data.points.last?.label.prefix(4)
        let monthly = grain == 2 || (all && (days > 150 || spansYears))
        let ticks = min(last + 1, compact ? 3 : !all && days == 7 ? 4 : 5)
        HStack(spacing: 0) {
            ForEach(0..<ticks, id: \.self) { tick in
                if tick != 0 { Spacer() }
                let i = (tick * last + (ticks - 1) / 2) / max(1, ticks - 1)
                let date = data.points[i].label
                Text(monthly ? date.dropFirst(2).prefix(5).replacingOccurrences(of: "-", with: "/") : String(date.suffix(5)))
            }
        }.ui(10.5, .regular, Theme.control).padding(.bottom, 7).ruled()
        readout
    }

    private func line(_ x: Int, _ y: Double, _ prior: Bool) -> some ChartContent {
        LineMark(x: .value("日期", x), y: .value("累计", y), series: .value("系列", prior ? reference : label))
            .interpolationMethod(.monotone).foregroundStyle(prior ? Theme.faint : Theme.graphite)
            .lineStyle(.init(lineWidth: prior ? 1.25 : 1.5, lineCap: .round, dash: prior ? [4, 3] : []))
    }

    private var readout: some View {
        let value = cursor?.cumulative ?? data.total
        let previous = cursor?.prior ?? data.priorTotal
        return HStack(spacing: 4) {
            if let cursor {
                Text(all ? cursor.label : String(cursor.label.suffix(5)))
                Text((grain == 0 ? "· 当日 +" : "· 当期 +") + format(cursor.delta) + " · 累计")
            } else { Text(period + "累计") }
            Text(format(value)).ui(11.5, .semibold)
            if cursor == nil {
                if all { Text("· 跨 \(days) 天") }
                Text("· 日均 " + format(data.dailyAverage))
            }
            if previous > 0 {
                Text("· 较" + reference)
                Text(String(format: "%+.1f%%", (value / previous - 1) * 100))
                    .ui(11.5, .medium, value < previous ? Theme.done : Theme.ink2)
            }
            Spacer(minLength: 0)
            if data.hasPrior { Text(reference + "同期 " + format(previous)) }
        }.ui(11.5, .regular, Theme.control)
    }
}
