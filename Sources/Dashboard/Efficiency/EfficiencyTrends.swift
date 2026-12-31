import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

struct EfficiencyTrends: View {
    @Bindable var state: EfficiencyState
    let report: EfficiencyReport
    let compact: Bool
    private var height: CGFloat { compact ? 148 : 168 }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                InsetSeg(items: ["每日节奏", "24 小时作息", "阶段耗时", "CI 趋势"], selected: $state.chart, compact: true)
                Spacer(minLength: 2)
                tools
            }
            Group {
                switch state.chart {
                case 1:
                    if report.commits == 0 { Notice(title: "所选范围没有本人提交") }
                    else {
                        StackedBarChart(buckets: report.hours.enumerated().map {
                            .init(label: String(format: "%02d 时", $0.offset), base: 0, cap: Double($0.element))
                        }, format: { "\(Int($0)) 次提交" })
                    }
                case 2:
                    if report.stages.isEmpty { Notice(title: "任务收工后可查看各阶段耗时") }
                    else { stages }
                case 3:
                    if report.ci.firstCount == 0 {
                        Notice(title: "暂无 CI 首跑记录", detail: "在「工作区与预设」中选择 CI 适配器，测试连接并同步。")
                    } else { EfficiencyPlot(report: report, ci: true, tokens: false) }
                default:
                    if report.repositoryCount == 0 {
                        Notice(title: "还没有可统计的 Git 仓库",
                               detail: report.warnings.first ?? "点「配置数据源」，添加代码工作区并开启开发效能统计。")
                    } else if report.commits == 0 {
                        Notice(title: "所选范围没有本人提交", detail: report.warnings.first ?? "可切换时间范围，或在工作区补充 Git 用户名和邮箱。")
                    } else {
                        EfficiencyPlot(report: report, ci: false, tokens: state.showTokens && !report.single)
                    }
                }
            }.frame(height: height)
        }.padding(14).surfaceCard()
    }

    private var stages: some View {
        let longest = report.stages.map(\.seconds).max() ?? 1
        let rows = min(compact ? 6 : 7, max(3, report.stages.count))
        return ScrollView {
            VStack(spacing: 0) {
                ForEach(report.stages.indices, id: \.self) { i in
                    let stage = report.stages[i]
                    HStack(spacing: 14) {
                        Text(stage.name).ui(12.5, .medium).frame(width: 130, alignment: .leading).help(stage.name)
                        ShareBar(fraction: stage.seconds / longest, color: Theme.graphite)
                        Text(EfficiencyFormat.duration(stage.seconds)).ui(12.5, .semibold)
                            .frame(width: 104, alignment: .trailing)
                    }.lineLimit(1).frame(height: height / CGFloat(rows))
                }
            }.frame(minHeight: height)
        }.scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder private var tools: some View {
        switch state.chart {
        case 1:
            Text("按作者时间 · 北京时间 · 峰值 \(report.hours.max() ?? 0) 次/小时").ui(11, .regular, Theme.control)
        case 2: Text("已交付任务 · 各阶段平均耗时").ui(11, .regular, Theme.control)
        case 3:
            Legend(label: report.range.count > 60 ? "每周一次通过率" : "每日一次通过率", color: Theme.done)
        default:
            if !compact {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Array(report.projects.prefix(3).indices), id: \.self) { i in
                            Legend(label: report.projects[i].name, color: EfficiencyPlot.color(i))
                        }
                        if report.projects.count > 3 { Legend(label: "其他", color: EfficiencyPlot.color(3)) }
                    }.fixedSize()
                    Text("分项目提交").ui(11, .regular, Theme.control)
                }
            }
            if !report.single && !report.tokens.isEmpty {
                Button { state.showTokens.toggle() } label: {
                    Legend(label: "同期非缓存 Token", color: state.showTokens ? Theme.done : Theme.faint)
                }.controlID("efficiency-token-line").help("按独立刻度显示或隐藏全机 Token 走势")
            }
            Text("峰值 \(report.daily.values.max() ?? 0) 次/日").ui(11, .regular, Theme.control).fixedSize()
        }
    }
}

private struct EfficiencyPlot: View {
    struct Column {
        let date, tick: String
        let parts: [Int]
        var line: Double?
        var detail: String
        var count: Int { parts.reduce(0, +) }
    }

    let columns: [Column]
    let ci: Bool
    @State private var cursor = ChartCursor()

    init(report: EfficiencyReport, ci: Bool, tokens: Bool) {
        self.ci = ci
        if ci {
            let weekly = report.range.count > 60
            func start(_ day: Int) -> Int { weekly ? day - (day + 3) % 7 : day }
            let runs = report.ci.changes.map(\.first).filter { report.range.contains($0.day) }
            let batches = Dictionary(grouping: runs) { start($0.day) }
            columns = stride(from: start(report.range.lowerBound), through: report.range.upperBound, by: weekly ? 7 : 1).map { day in
                let values = batches[day] ?? []
                let passed = values.count(where: \.passed)
                let rate = values.isEmpty ? nil : Double(passed) / Double(values.count)
                let date = LocalDay.string(day)
                return Column(date: date + (weekly ? " 当周" : ""), tick: String(date.suffix(5)), parts: [], line: rate,
                              detail: values.isEmpty ? "暂无首跑" : "首绿 \(passed)/\(values.count) · \(EfficiencyFormat.percent(rate))")
            }
        } else {
            columns = report.range.map { day in
                let date = LocalDay.string(day)
                let count = report.daily[day] ?? 0
                var parts = report.projects.prefix(3).map { $0.daily[day] ?? 0 }
                if report.projects.count > 3 { parts.append(count - parts.reduce(0, +)) }
                let fresh = tokens ? report.tokens[day].map { Double($0) } : nil
                let detail = "\(count) 次提交" + (fresh.map { " · \(Display.count($0)) 非缓存 Token" } ?? "")
                return Column(date: date, tick: String(date.suffix(5)), parts: parts, line: fresh, detail: detail)
            }
        }
    }

    static func color(_ index: Int) -> Color { Theme.graphite.opacity([0.94, 0.68, 0.44, 0.23][index]) }

    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { geo in
                let step = geo.size.width / CGFloat(columns.count)
                Canvas { context, size in
                    for i in 0...4 {
                        let y = size.height * CGFloat(i) / 4
                        context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: Theme.pixel)), with: .color(Theme.lineSoft))
                    }
                    let peak = CGFloat(max(1, columns.map(\.count).max() ?? 0))
                    let maximum = ci ? 1 : max(1, columns.compactMap(\.line).max() ?? 0)
                    var previous: CGPoint?
                    var path = Path()
                    for (index, column) in columns.enumerated() {
                        let x = (CGFloat(index) + 0.5) * step
                        if column.count > 0 { bars(&context, column, x, step, size.height, peak) }
                        guard let line = column.line else { previous = nil; continue }
                        let y = 2 + (size.height - 4) * (1 - CGFloat(line / maximum))
                        let point = CGPoint(x: x, y: y)
                        if let previous {
                            let mid = (point.x + previous.x) / 2
                            path.addCurve(to: point, control1: CGPoint(x: mid, y: previous.y), control2: CGPoint(x: mid, y: y))
                        } else { path.move(to: point) }
                        if ci || step > 80 {
                            context.fill(Path(ellipseIn: CGRect(x: x - 2, y: y - 2, width: 4, height: 4)), with: .color(Theme.done))
                        }
                        previous = point
                    }
                    context.stroke(path, with: .color(Theme.done), lineWidth: 1.65)
                }.overlay {
                    CursorLayer(cursor: cursor) { i in
                        if let i, columns.indices.contains(i) {
                            Hairline(axis: .vertical, color: Theme.control)
                                .position(x: (CGFloat(i) + 0.5) * step, y: geo.size.height / 2)
                        }
                    }.allowsHitTesting(false)
                }.scrub("efficiency", size: geo.size) { point in
                    cursor.move(ChartScrub.column(point, width: geo.size.width, count: columns.count))
                }
            }
            CursorLayer(cursor: cursor) { index in
                HStack {
                    if let index, columns.indices.contains(index) {
                        Text(columns[index].date + " · " + columns[index].detail).controlID("efficiency-readout")
                    } else {
                        let ticks = min(5, columns.count)
                        ForEach(0..<ticks, id: \.self) { i in
                            if i > 0 { Spacer() }
                            Text(columns[i * (columns.count - 1) / max(1, ticks - 1)].tick)
                        }
                    }
                }.ui(11, .regular, Theme.control)
            }
        }
    }

    private func bars(_ context: inout GraphicsContext, _ column: Column, _ x: CGFloat,
                      _ step: CGFloat, _ height: CGFloat, _ peak: CGFloat) {
        let width = min(52, step * (step < 5 ? 1 : 0.72))
        var y = height
        let top = column.parts.lastIndex(where: { $0 > 0 })
        for (i, value) in column.parts.enumerated() where value > 0 {
            let h = height * CGFloat(value) / peak
            y -= h
            let radius = i == top ? min(Theme.barRadius, min(h, width / 2)) : 0
            let rect = CGRect(x: x - width / 2, y: y, width: width, height: h > 2 ? h - Theme.pixel : h)
            let shape = UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius)
            context.fill(shape.path(in: rect), with: .color(Self.color(i)))
        }
    }
}
