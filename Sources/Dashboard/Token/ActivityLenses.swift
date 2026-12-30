import SwiftUI
import WorkbenchCore
import MenuPanel
import Instrument

struct ActivityMap: View {
    @Bindable var state: TokenState
    @State private var cursor = ChartCursor()
    static let colors = Theme.heat

    var body: some View {
        let days = state.recentActivity
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                InsetSeg(items: ["Token", "费用"], selected: $state.heatMetric.choiceIndex, compact: true)
                Spacer()
                Text("最近 \(days.count) 天").ui(11.5, .regular, Theme.ink2)
                HStack(spacing: 3) {
                    Text("少")
                    ForEach(Self.colors.indices, id: \.self) { RoundedRectangle(cornerRadius: 2).fill(Self.colors[$0]).frame(width: 10, height: 10) }
                    Text("多")
                }.ui(10, .regular, Theme.control)
            }
            if let start = days.first {
                let monday = start.id - (start.id + 3) % 7
                let weeks = (days.count + start.id - monday + 6) / 7
                weeksView(days, monday: monday, columns: weeks).frame(height: 112)
            }
            if let last = days.last {
                CursorLayer(cursor: cursor) { selection in
                    let index = selection.map { $0 - days[0].id } ?? -1
                    let day = days.indices.contains(index) ? days[index] : last
                    HStack {
                        Text(day.label).ui(12, .medium).controlID(selection == nil ? "" : "readout-heat")
                        if cursor.locked != nil {
                            Text("已锁定 · 再点解除").ui(11, .regular, Theme.control).controlID("heat-lock")
                        }
                        Spacer()
                        Text(value(day) + " · \(day.calls.formatted()) 次调用").ui(12, .medium, Theme.graphite)
                    }
                }
            }
        }
    }

    private func weeksView(_ days: [ActivityCell], monday: Int, columns: Int) -> some View {
        let offset = monday - days[0].id
        return HStack(spacing: 6) {
            VStack(spacing: 0) {
                Text("一")
                Spacer()
                Text("四")
                Spacer()
                Text("日")
            }.ui(10, .regular, Theme.control)
            GeometryReader { geo in
                let cell = CGSize(width: geo.size.width / CGFloat(columns), height: geo.size.height / 7)
                let dayAt: (CGPoint) -> Int? = { point in
                    guard let week = ChartScrub.column(point, width: geo.size.width, count: columns),
                          cell.height > 0 else { return nil }
                    let i = week * 7 + min(6, max(0, Int(point.y / cell.height))) + offset
                    return days.indices.contains(i) ? days[i].id : nil
                }
                Canvas { context, _ in
                    for week in 0..<columns {
                        for weekday in 0..<7 {
                            let i = week * 7 + weekday + offset
                            guard days.indices.contains(i) else { continue }
                            let day = days[i]
                            let rect = CGRect(x: CGFloat(week) * cell.width, y: CGFloat(weekday) * cell.height,
                                              width: max(1, cell.width - 2), height: max(1, cell.height - 2))
                            context.fill(Path(roundedRect: rect, cornerRadius: 2),
                                         with: .color(Self.colors[day.level]))
                        }
                    }
                }.overlay {
                    CursorLayer(cursor: cursor) { selection in
                        if let selection, days.indices.contains(selection - days[0].id) {
                            let slot = selection - monday
                            RoundedRectangle(cornerRadius: 2).fill(Theme.ink)
                                .frame(width: max(1, cell.width - 2), height: max(1, cell.height - 2))
                                .position(x: (CGFloat(slot / 7) + 0.5) * cell.width - 1,
                                          y: (CGFloat(slot % 7) + 0.5) * cell.height - 1)
                        }
                    }.allowsHitTesting(false)
                }.scrub("heat", size: geo.size, click: { cursor.toggle(dayAt($0)) }) {
                    cursor.move($0.flatMap(dayAt))
                }
            }
        }
    }

    private func value(_ day: ActivityCell) -> String {
        state.heatMetric == .cost ? Metric.money(day.value, fx: state.fx == nil ? nil : 1) : state.count(day.value) + " Token"
    }
}

struct MigrationView: View {
    let state: TokenState
    @State private var cursor = ChartCursor()
    private static let columns = [GridItem(.flexible()), GridItem(.flexible())]

    var body: some View {
        let points = state.migration
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("平台份额迁移 · " + state.comparisonRange).ui(12.5, .semibold)
                Spacer()
                Text("每期合计 100%").ui(11, .regular, Theme.control)
            }
            if let last = points.last, !last.parts.isEmpty {
                plot(points).frame(height: 110)
                CursorLayer(cursor: cursor) { cursor in
                    let selected = cursor.flatMap { points.indices.contains($0) ? points[$0] : nil } ?? last
                    HStack {
                        Text(points[0].label)
                        if let cursor, cursor > 0 && cursor < points.count - 1 {
                            Spacer()
                            Text(selected.label).foregroundStyle(Theme.graphite)
                        }
                        if points.count > 1 {
                            Spacer()
                            Text(points[points.count - 1].label)
                        }
                    }.ui(11, .regular, Theme.ink2).controlID(cursor == nil ? "" : "readout-migration")
                    LazyVGrid(columns: Self.columns, spacing: 8) {
                        ForEach(selected.parts.indices, id: \.self) { i in
                            let part = selected.parts[i]
                            HStack {
                                Legend(label: TokenState.clientName(part.label), color: Theme.series[i % Theme.series.count])
                                Spacer(minLength: 0)
                                Text(Display.percent(part.share * 100)).ui(11.5, .medium)
                            }
                        }
                    }
                }
            } else { Notice(title: "所选范围暂无用量") }
        }
    }

    private func plot(_ points: [PlatformPeriod]) -> some View {
        GeometryReader { geo in
            let width = geo.size.width / CGFloat(points.count)
            Canvas { context, size in
                for (i, period) in points.enumerated() {
                    var y = size.height
                    for (j, part) in period.parts.enumerated() where part.share > 0 {
                        let height = size.height * part.share
                        y -= height
                        let frame = CGRect(x: CGFloat(i) * width, y: y, width: width > 6 ? width - 1.5 : width, height: height)
                        context.fill(Path(frame), with: .color(Theme.series[j % Theme.series.count]))
                    }
                }
            }.overlay {
                CursorLayer(cursor: cursor) { index in
                    if let index, points.indices.contains(index) {
                        let rect = CGRect(x: CGFloat(index) * width, y: 0, width: width > 6 ? width - 1.5 : width,
                                          height: geo.size.height)
                        ColumnFocus(rect: rect, opacity: 0.28)
                        Path(rect.insetBy(dx: 0.5, dy: 0.5)).stroke(Theme.ink, lineWidth: 1)
                    }
                }.allowsHitTesting(false)
            }.clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .scrub("migration", size: geo.size) {
                    cursor.move(ChartScrub.column($0, width: geo.size.width, count: points.count))
                }
        }
    }
}

struct EfficiencyView: View {
    let state: TokenState

    var body: some View {
        let rows = state.lifecycle
        let comparison = state.efficiency
        let maxTokens = max(1, comparison.map(\.tokensPerCall).max() ?? 0)
        HStack(spacing: 14) {
            Text("模型生命周期")
            Spacer()
            Text("Token / 次")
            Text("命中率").frame(width: 92, alignment: .trailing)
        }.ui(11.5, .regular, Theme.control).padding(.horizontal, 14).frame(height: 34).ruled()
        let catalog = state.book?.models ?? []
        LazyVStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                let item = comparison.first { $0.name == row.name }
                let vendor = catalog.first { $0.name == row.name }?.vendor ?? ""
                AlignedBarRow(brand: BrandLogos.modelMark(row.name, vendor: vendor), title: row.name,
                              caption: "\(row.first) 至 \(row.last) · \(row.activeDays) 天",
                              fraction: (item?.tokensPerCall ?? 0) / maxTokens,
                              quantity: item.map { state.count($0.tokensPerCall) } ?? "无记录",
                              amount: item?.hitRate.map { Display.percent($0 * 100) } ?? "未统计")
                    .help("\(row.peak) 达到单日峰值 \(row.peakTokens.formatted()) Token")
            }
        }
        if rows.isEmpty { Notice(title: "所选范围暂无模型记录") }
    }
}
