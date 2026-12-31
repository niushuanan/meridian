import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

struct EfficiencyDetails: View {
    @Bindable var state: EfficiencyState
    let report: EfficiencyReport
    let compact: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: compact ? 8 : 14) {
                Text("项目效能").ui(13, .semibold)
                InsetSeg(items: ["按项目", "提交热力图", "CI 门禁记录", "代码结构"], selected: $state.detail, compact: true)
                Spacer(minLength: 0)
                if state.detail == 0 {
                    SelectMenu(value: state.order, options: [
                        SelectOption(0, "按有效提交"), SelectOption(1, "按耗时从短到长"),
                        SelectOption(2, "按一次通过率"), SelectOption(3, "按活跃天数")
                    ]) { state.order = $0 }.controlID("efficiency-sort")
                }
            }.padding(.horizontal, 14).frame(height: 46).ruled()
            switch state.detail {
            case 1:
                CommitMap(report: report).id(report.range.lowerBound)
            case 2:
                if report.ci.changes.isEmpty { Notice(title: "暂无已完成的 CI 门禁记录").frame(height: 112) }
                else { rows(report.ci.changes, height: 48, row: gate) }
            case 3:
                if report.commits == 0 { Notice(title: "暂无提交").frame(height: 112) }
                else { CommitTypes(report: report) }
            default:
                if report.projects.isEmpty { Notice(title: "启用代码工作区后可查看项目明细").frame(height: 112) }
                else { rows(projects, height: 37, row: project) }
            }
        }.surfaceCard()
    }

    private var projects: [ProjectEfficiency] {
        switch state.order {
        case 1: report.projects.sorted { ($0.average ?? .infinity) < ($1.average ?? .infinity) }
        case 2: report.projects.sorted { ($0.ci.firstRate ?? -1) > ($1.ci.firstRate ?? -1) }
        case 3: report.projects.sorted { $0.daily.count > $1.daily.count }
        default: report.projects
        }
    }

    private func rows<Item, Row: View>(_ items: [Item], height: CGFloat, row: @escaping (Item) -> Row) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(items.indices, id: \.self) { i in
                    row(items[i]).frame(height: height)
                        .overlay(alignment: .bottom) { if i + 1 < items.count { Hairline() } }
                }
            }.padding(.horizontal, 16)
        }.frame(height: CGFloat(min(5, items.count)) * height)
            .scrollBounceBehavior(.basedOnSize)
    }

    private func project(_ item: ProjectEfficiency) -> some View {
        let peak = max(1, report.projects.first?.commits ?? 0)
        let platforms = item.platforms.map(\.label).joined(separator: " · ")
        let rate = item.ci.firstRate
        let tone = rate.map { $0 >= 0.8 ? Theme.done : Theme.ink2 } ?? Theme.control
        return HStack(spacing: compact ? 8 : 14) {
            HStack(spacing: 7) {
                Text(item.name).ui(12.5, .medium).help(item.name)
                if !platforms.isEmpty {
                    Text(platforms).ui(11, .regular, Theme.control)
                        .padding(.horizontal, 5).frame(height: 18).insetWell(radius: 4, color: Theme.segTrack)
                        .help(platforms)
                }
            }.frame(width: compact ? 194 : 224, alignment: .leading)
            ShareBar(fraction: Double(item.commits) / Double(peak), color: Theme.graphite)
            Text("\(item.commits.formatted()) 提交").frame(width: 78, alignment: .trailing)
            Text("均耗 " + EfficiencyFormat.duration(item.average)).frame(width: 100, alignment: .trailing)
                .help("已交付 \(item.delivered) 单")
            Text("CI " + EfficiencyFormat.percent(rate)).ui(11.5, .medium, tone)
                .padding(.horizontal, 7).frame(height: 19).insetWell(radius: 10, color: tone.opacity(0.12))
                .frame(width: 76, alignment: .trailing)
                .help("首次即绿 \(item.ci.firstPassed) / \(item.ci.firstCount)")
            Text("活跃 \(item.daily.count) 天").frame(width: 80, alignment: .trailing)
        }.ui(12, .medium).lineLimit(1)
    }

    private func gate(_ change: CIChange) -> some View {
        let initial = change.first.passed
        let inRange = report.range.contains(change.first.day)
        var failed = change.attempts.filter { report.range.contains($0.day) }.flatMap(\.failed)
        if inRange { failed += change.first.failed }
        let gates = Dictionary(grouping: failed, by: { $0 }).keys.sorted().joined(separator: "、")
        let status = (inRange ? "" : "此前") + (initial ? "首跑通过" : "首跑失败")
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(change.repository + " · " + change.label).ui(12.5, .medium)
                Text(Display.date(change.latest, "yyyy-MM-dd HH:mm") + " · " + change.first.branch)
                    .ui(11, .regular, Theme.control)
            }.frame(width: compact ? 212 : 270, alignment: .leading)
            Text(status).ui(12, .medium, initial ? Theme.done : Theme.failed)
            Text("共 \(change.attempts.count) 次").ui(11.5, .regular, Theme.control)
            Spacer(minLength: 0)
            Text(gates.isEmpty ? "—" : gates).ui(12, .regular, Theme.ink2).help(gates)
        }.lineLimit(1)
    }
}

private struct CommitMap: View {
    let report: EfficiencyReport
    @State private var cursor = ChartCursor()

    var body: some View {
        let count = min(350, report.range.count)
        let start = report.range.upperBound - count + 1
        let counts = (start...report.range.upperBound).map { Double(report.daily[$0] ?? 0) }
        let scale = HeatScale(counts)
        let short = count <= 120
        let layout = short ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(spacing: 10))
        layout {
            ActivityGrid(name: "commits", start: start, levels: counts.map(scale.level), cursor: cursor)
                .frame(width: short ? CGFloat(max(74, (count / 7 + 2) * 20)) : nil, height: 112)
            CursorLayer(cursor: cursor) { selection in
                let last = report.range.upperBound
                let day = selection ?? max(start, report.daily.keys.max() ?? last)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(LocalDay.string(day) + " · \(report.daily[day] ?? 0) 次提交").ui(12, .semibold)
                            .controlID("commit-day")
                        Spacer()
                        Text("最近 \(count) 天 · 点击锁定日期").ui(11, .regular, Theme.control)
                    }
                    let active = report.projects.filter { $0.daily[day] != nil }
                    ForEach(active.indices, id: \.self) { i in
                        let item = active[i]
                        HStack {
                            Text(item.name + " · \(item.daily[day] ?? 0) 次").ui(12, .medium)
                            Text(item.subjects[day] ?? "").ui(12, .regular, Theme.control).lineLimit(1)
                                .help(item.subjects[day] ?? "")
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }.padding(16)
    }
}
