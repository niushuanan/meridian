import SwiftUI
import Charts
import WorkbenchCore
import MenuPanel

struct Trends: View {
    @Bindable var state: TokenState
    @State private var cursor = ChartCursor()

    var body: some View {
        let values = state.rhythm
        let plot = RhythmPlot(values, state.comparison?.periods ?? [], mode: state.rhythmMode, metric: state.metric, unit: state.unit)
        VStack(alignment: .leading, spacing: 10) {
            Text(state.comparisonRange + " · " + ["每日", "每周", "每月"][state.grain]).ui(11.5, .regular, Theme.control)
            if values.isEmpty || plot.high == 0 {
                Notice(title: "所选范围暂无数据")
            } else {
                chart(plot).frame(height: 108)
                footer(plot)
            }
        }
    }

    private func value(_ number: Double, axis: Bool = false) -> String {
        if state.rhythmMode == .usage {
            if state.metric == .cache { return Display.percent(number) }
            if state.metric == .cost { return Metric.money(number, fx: state.fx, precision: axis ? 0 : 2) }
        }
        return state.count(number, compact: axis)
    }

    private func chart(_ data: RhythmPlot) -> some View {
        let count = data.rows.count
        let end = Double(count) - 0.5
        let ticks = data.ticks
        let line = state.rhythmMode == .usage && count > 1
        return Chart {
            if line {
                ForEach(data.rows) { row in
                    LineMark(x: .value("期", row.id), y: .value("用量", row.primary), series: .value("项目", "用量"))
                        .interpolationMethod(.monotone).foregroundStyle(Theme.graphite).lineStyle(.init(lineWidth: 1.5))
                }
            }
            ForEach(data.rows) { row in
                if let value = row.secondary {
                    LineMark(x: .value("期", row.id), y: .value("参照", value * data.factor), series: .value("项目", "参照"))
                        .interpolationMethod(.monotone).foregroundStyle(Theme.done)
                        .lineStyle(.init(lineWidth: 1.6, dash: state.rhythmMode == .usage ? [5, 3] : []))
                }
            }
        }
        .chartXScale(domain: -0.5...end, range: .plotDimension(startPadding: 0, endPadding: 0))
        .chartYScale(domain: 0...max(1, data.high))
        .chartXAxis {
            AxisMarks(values: ticks) { tick in
                if let i = tick.as(Int.self), data.rows.indices.contains(i) {
                    AxisValueLabel(anchor: i == 0 ? .topLeading : i == count - 1 ? .topTrailing : .top, verticalSpacing: 7) {
                        Text(data.rows[i].label).ui(10.5, .regular, Theme.ink2)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { tick in
                AxisValueLabel { Text(value(tick.as(Double.self) ?? 0, axis: true)).ui(10.5, .regular, Theme.ink2) }
            }
            if data.dual {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { tick in
                    AxisValueLabel { Text(data.secondaryLabel((tick.as(Double.self) ?? 0) / data.factor, axis: true)).ui(10.5, .regular, Theme.done) }
                }
            }
        }
        .chartLegend(.hidden)
        .chartPlotStyle { marks in
            marks.background { if !line { bars(data) } }
        }
        .chartOverlay { proxy in
            CursorLayer(cursor: cursor) { index in
                let selected = index.flatMap { data.rows.indices.contains($0) ? data.rows[$0] : nil }
                let anchor = line ? selected.map { (Double($0.id), $0.primary) } : nil
                ScrubOverlay(proxy: proxy, name: "rhythm", anchor: anchor, ruleX: selected.map { Double($0.id) }) {
                    cursor.move(ChartScrub.nearest($0, count: count))
                }
            }
        }
    }

    // Keep the reference line above the column highlight. The bars only change with data or size.
    private func bars(_ data: RhythmPlot) -> some View {
        GeometryReader { geo in
            let step = geo.size.width / CGFloat(data.rows.count)
            let scale = geo.size.height / max(1, data.high)
            Canvas { context, size in
                for bar in data.bars {
                    let rect = CGRect(x: (Double(bar.index) + 0.5 - data.halfWidth) * step,
                                      y: size.height - bar.top * scale, width: data.halfWidth * 2 * step,
                                      height: (bar.top - bar.bottom) * scale)
                    let radius: CGFloat = data.rows.count > 70 || bar.bottom > 0 ? 0 : 2
                    context.fill(Path(roundedRect: rect, cornerRadius: radius), with: .color(bar.color))
                }
            }.overlay {
                CursorLayer(cursor: cursor) { index in
                    if let index, data.rows.indices.contains(index) {
                        let rect = CGRect(x: CGFloat(index) * step, y: 0, width: step, height: geo.size.height)
                        ColumnFocus(rect: rect, opacity: 0.4)
                    }
                }
            }
        }
    }

    private func footer(_ data: RhythmPlot) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if state.rhythmMode == .platforms {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], spacing: 6) {
                    ForEach(data.clients.indices, id: \.self) { i in
                        Legend(label: TokenState.clientName(data.clients[i]), color: Theme.series[i % Theme.series.count])
                    }
                }
            }
            HStack(spacing: 12) {
                switch state.rhythmMode {
                case .usage:
                    Legend(label: state.metric.name, color: Theme.graphite)
                    if data.rows.count >= 7 { Legend(label: "7 期均线", color: Theme.done) }
                case .platforms: EmptyView()
                case .cache:
                    Legend(label: "缓存读取", color: Theme.graphite)
                    Legend(label: "缓存写入", color: Theme.series[2])
                    Legend(label: "命中率 · 右轴", color: Theme.done)
                case .calls:
                    Legend(label: "调用次数", color: Theme.graphite)
                    Legend(label: "单次 Token · 右轴", color: Theme.done)
                }
                Spacer(minLength: 0)
                CursorLayer(cursor: cursor) { index in
                    let row = index.flatMap { data.rows.indices.contains($0) ? data.rows[$0] : nil } ?? data.rows.last
                    if let row {
                        HStack(spacing: 7) {
                            Text(row.label)
                            Text(value(row.primary))
                            if let second = row.secondary {
                                Text(data.dual ? data.secondaryLabel(second) : "均线 " + value(second)).foregroundStyle(Theme.done)
                            }
                        }.ui(11, .medium, Theme.ink2).lineLimit(1).fixedSize()
                    }
                }
            }.frame(height: 15)
        }
    }
}

private struct RhythmPlot {
    struct Row: Identifiable {
        let id: Int, label: String, primary: Double, secondary: Double?
    }
    struct Bar {
        let index: Int, bottom, top: Double, color: Color
    }

    private(set) var rows = [Row]()
    private(set) var bars = [Bar]()
    private(set) var high = 0.0, factor = 1.0
    let mode: RhythmMode
    let unit: TokenUnit
    let clients: [String]
    var dual: Bool { mode == .calls || mode == .cache }
    var halfWidth: Double { rows.count > 70 ? 0.5 : rows.count < 4 ? 0.13 : 0.33 }
    var ticks: [Int] {
        let last = rows.count - 1
        let n = max(1, min(7, last))
        return last <= 0 ? [0] : (0...n).map { $0 * last / n }
    }
    func secondaryLabel(_ value: Double, axis: Bool = false) -> String {
        mode == .cache ? Display.percent(value * 100) : Display.count(value, unit: unit, compact: axis)
    }

    init(_ points: [RhythmPoint], _ periods: [Period], mode: RhythmMode, metric: Metric, unit: TokenUnit) {
        self.mode = mode
        self.unit = unit
        clients = points.first?.platforms.map(\.label) ?? []
        var rolling = 0.0
        for (i, p) in points.enumerated() {
            var primary = Double(p.tokens)
            var secondary: Double?
            switch mode {
            case .usage:
                primary = metric.value(periods[i].sum) ?? 0
                if metric == .total { secondary = p.mean7 }
                else {
                    rolling += primary
                    if i >= 7 { rolling -= rows[i - 7].primary }
                    if i >= 6 { secondary = rolling / 7 }
                }
            case .platforms:
                var base = 0.0
                for (j, part) in p.platforms.enumerated() where part.tokens > 0 {
                    let top = base + Double(part.tokens)
                    bars.append(Bar(index: i, bottom: base, top: top, color: Theme.series[j % Theme.series.count]))
                    base = top
                }
            case .cache:
                primary = Double(p.read ?? 0) + Double(p.write ?? 0)
                secondary = p.hitRate
            case .calls:
                primary = Double(p.calls ?? 0)
                secondary = p.tokensPerCall
            }
            if mode != .platforms && (mode != .usage || points.count == 1) {
                let base = Double(p.read ?? 0)
                bars.append(Bar(index: i, bottom: 0, top: mode == .cache ? base : primary, color: Theme.graphite))
                if mode == .cache && primary > base {
                    bars.append(Bar(index: i, bottom: base, top: primary, color: Theme.series[2]))
                }
            }
            high = max(high, primary)
            let label = p.label.count == 10 ? String(p.label.suffix(5)) : p.label
            rows.append(Row(id: i, label: label, primary: primary, secondary: secondary))
        }
        high = mode == .usage && metric == .cache ? 100 : high * 1.08
        if dual && high > 0 {
            factor = high / (mode == .cache ? 1 : max(1, (rows.compactMap(\.secondary).max() ?? 0) * 1.08))
        }
    }
}
