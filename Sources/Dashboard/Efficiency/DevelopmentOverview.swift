import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

enum EfficiencyFormat {
    static func duration(_ seconds: TimeInterval?) -> String {
        guard let seconds else { return "—" }
        let minutes = Int((seconds / 60).rounded())
        if minutes == 0 { return "不到 1 分钟" }
        if minutes >= 600 { return String(format: "%.1f 小时", seconds / 3600) }
        return "\(minutes) 分钟"
    }

    static func percent(_ rate: Double?) -> String {
        rate.map { String(format: "%.1f%%", $0 * 100) } ?? "—"
    }
}

struct DevelopmentOverview: View {
    @Bindable var state: EfficiencyState
    let compact: Bool
    @Environment(Workspace.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            toolbar.frame(maxWidth: Theme.maxPageWidth).padding(.horizontal, 24).padding(.top, 14)
            if let report = state.report {
                ScrollView {
                    VStack(spacing: 10) {
                        stats(report)
                        EfficiencyTrends(state: state, report: report, compact: compact)
                        EfficiencyDetails(state: state, report: report, compact: compact)
                        EfficiencyInsights(state: state, report: report)
                    }.frame(maxWidth: Theme.maxPageWidth)
                        .padding(.horizontal, 24).padding(.vertical, 16).frame(maxWidth: .infinity)
                }.scrollBounceBehavior(.basedOnSize)
            } else {
                Notice(title: state.issue.isEmpty ? "正在读取工作区和交付记录" : state.issue)
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: compact ? 6 : 10) {
            InsetSeg(items: ["今天", "7 天", "30 天", "全部"], selected: $state.range, compact: compact)
            SelectMenu(value: state.project, options: [SelectOption("", "全部项目")] +
                       state.projects.map { SelectOption($0, $0) }, maxWidth: compact ? 98 : 160) {
                state.project = $0
            }.controlID("efficiency-project")
            InsetSeg(items: ["纯代码", "含 Merge"], selected: $state.merge, compact: compact)
                .help("纯代码仅排除合并提交。两种口径都只统计本人的提交。")
            Spacer(minLength: 0)
            if let report = state.report {
                let warnings = report.warnings + (state.issue.isEmpty ? [] : [state.issue])
                let title = "\(report.repositoryCount) 仓库 · CI 已连 \(report.connected) 源"
                HStack(spacing: 5) {
                    if !warnings.isEmpty {
                        Image(systemName: "exclamationmark.triangle").ui(11, .medium, Theme.waiting)
                    } else if report.connected > 0 {
                        Image(systemName: "checkmark").ui(11, .semibold, Theme.done)
                    }
                    Text(title).ui(compact ? 11 : 12, .medium, Theme.ink2)
                }.padding(.horizontal, 8).frame(height: 24).insetWell(radius: 6)
                    .help(warnings.isEmpty ? "自动同步间隔 15 分钟，可随时手动刷新。" : warnings.joined(separator: "\n"))
            }
            ActionButton("配置数据源", kind: .outline) { model.navigate(.settings, id: "section:workspaces") }
                .controlID("efficiency-settings")
        }
    }

    private func stats(_ data: EfficiencyReport) -> some View {
        let activity = "活跃 \(data.active) / \(data.range.count) 天 · 连更 \(data.streak) 天"
        let deliveries = "已交付 \(data.completed) 单 · 返工 \(EfficiencyFormat.percent(data.reworkRate))"
        let ci = data.ci
        let pass = ci.firstCount == 0
            ? (data.connected > 0 ? "暂无已完成的首跑" : "请在工作区开启 CI 适配")
            : "首绿 \(ci.firstPassed)/\(ci.firstCount) · 总通过 \(EfficiencyFormat.percent(ci.totalRate))"
        let cost = data.costPerCommit.map {
            (data.total.missing > 0 ? "部分标价 " : "约 ") + Metric.money($0, fx: nil) + " / 提交"
        }
        let caption = data.single ? "Token 按全机口径统计" : cost ?? (data.commits == 0 ? "暂无有效提交" : "查看同期 Token 账单")
        let items: [StatsStrip.Item] = [
            .init(value: data.commits.formatted(), label: "有效提交数", caption: activity,
                  detail: "按作者时间和标题去重。连续天数从今天或昨天起向前统计。"),
            .init(value: EfficiencyFormat.duration(data.average), label: "平均任务耗时", caption: deliveries,
                  detail: "按收工日统计，从首次打卡到收工，包含等待时间。每单返工只计一次。"),
            .init(value: EfficiencyFormat.percent(ci.firstRate), label: "CI 一次通过率", caption: pass,
                  detail: "按本人代码变更的首轮结果统计，排除定时巡检。总通过率包含重跑。",
                  valueTone: ci.firstRate == nil ? Theme.ink : Theme.done),
            .init(value: data.tokensPerCommit.map { Display.count($0, unit: .million) } ?? "—",
                  label: "单次提交算力", caption: caption,
                  detail: "全机非缓存 Token 和等效费用分别除以有效提交数。点击查看同期账单。")
        ]
        return StatsStrip(items: items, selected: Binding(get: { [0, 0, 1, 2][state.chart] }, set: { index in
            if index == 3 {
                model.token.showBill(range: state.range)
                model.overviewTab = 0
            } else { state.chart = [0, 2, 3][index] }
        }))
    }
}
