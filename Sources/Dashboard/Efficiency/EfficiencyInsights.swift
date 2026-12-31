import SwiftUI
import WorkbenchCore

struct CommitTypes: View {
    let report: EfficiencyReport
    var body: some View {
        ForEach(CommitDay.kinds.indices, id: \.self) { i in
            let count = report.types[i]
            if count > 0 {
                let share = Double(count) / Double(max(1, report.commits))
                AlignedBarRow(brand: nil, title: CommitDay.kinds[i], caption: "", fraction: share,
                              quantity: "\(count) 次提交", amount: EfficiencyFormat.percent(share))
            }
        }
    }
}

struct EfficiencyInsights: View {
    let state: EfficiencyState
    let report: EfficiencyReport

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                FoldHeader(title: "提交类型与 CI 高频失败门禁", expanded: state.insights) {
                    state.insights.toggle()
                }
                Spacer(minLength: 6)
                Text(summary).ui(12, .medium, Theme.ink2).lineLimit(1).help(summary)
            }.padding(.horizontal, 16).frame(height: 36)
            SectionFold(expanded: state.insights) {
                Hairline()
                CommitTypes(report: report)
                let failures = report.ci.failures
                if failures.isEmpty {
                    Text(report.ci.total == 0 ? "暂无 CI 记录" : "暂无失败门禁记录")
                        .ui(12, .regular, Theme.control).padding(16)
                } else {
                    ForEach(Array(failures.prefix(5).indices), id: \.self) { i in
                        let gate = failures[i]
                        AlignedBarRow(brand: nil, title: gate.name, caption: "失败门禁",
                                      fraction: Double(gate.count) / Double(failures[0].count),
                                      quantity: "失败 \(gate.count) 次", amount: "", tone: Theme.failed)
                    }
                }
            }
        }.surfaceCard()
    }

    private var summary: String {
        let types = report.types.indices.filter { report.types[$0] > 0 }.sorted { report.types[$0] > report.types[$1] }
        var parts = types.prefix(2).map { i in
            CommitDay.kinds[i] + String(format: " %.0f%%", Double(report.types[i]) * 100 / Double(max(1, report.commits)))
        }
        if let gate = report.ci.failures.first { parts.append("\(gate.name) 失败 \(gate.count) 次") }
        return parts.joined(separator: " · ")
    }
}
