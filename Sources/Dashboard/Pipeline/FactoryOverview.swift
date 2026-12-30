import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

struct FactoryOverview: View {
    @Bindable var state: DeliveryState
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let tasks = state.overviewItems
        let stats = FactoryStats(state.items, now: state.now)
        let board = state.layout == 0
        VStack(alignment: .leading, spacing: board ? 6 : 17) {
            if !board { EfficiencyStrip(stats: stats) }
            HStack(spacing: 8) {
                if board { PaceLine(stats: stats) }
                else { FactoryHeading(title: state.layout == 1 ? "项目车间" : "任务状态") }
                Spacer(minLength: 0)
                InsetSeg(items: ["8 环节", "项目车间", "按状态"], selected: $state.layout, compact: compact)
            }.frame(height: board ? 36 : 28).padding(.horizontal, board ? 8 : 0)
            if tasks.isEmpty {
                if state.filter != nil {
                    Notice(title: state.filter == .done ? "今天还没有收工的任务" : "没有符合筛选条件的任务",
                           detail: "再点一次顶部筛选，回到未收工任务。")
                } else {
                    let count = state.completedToday.count
                    Notice(title: count > 0 ? "眼下所有活都收工啦" : "眼下没有进行中的任务",
                           detail: count > 0 ? "今日已搞定 \(count) 项，点顶部「今日搞定」或去「历史交付」看成果。" :
                            "之前的成果都在「历史交付」里。").controlID("factory-idle")
                }
            } else if board {
                StageKanban(state: state, tasks: tasks, compact: compact)
            } else if state.layout == 1 {
                let done = state.completedToday
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 296), spacing: 14, alignment: .top)],
                              alignment: .leading, spacing: 14) {
                        ForEach(projects(tasks), id: \.self) { project in
                            Workshop(state: state, name: project, items: tasks.filter { $0.project == project },
                                     completed: done.count { $0.project == project })
                        }
                    }.padding(.bottom, 20)
                }.scrollBounceBehavior(.basedOnSize).controlID("factory-projects")
            } else {
                columns(tasks)
            }
        }
        .padding(.top, board ? 6 : 20).padding(.horizontal, board ? 10 : 20)
        .animation(reduced ? nil : FactoryStyle.motion, value: state.layout)
        .animation(reduced ? nil : FactoryStyle.motion, value: tasks.map(\.id))
    }

    private func projects(_ tasks: [WorkItem]) -> [String] {
        var result = [String]()
        for item in tasks where !result.contains(item.project) { result.append(item.project) }
        return result
    }

    private func columns(_ tasks: [WorkItem]) -> some View {
        let states = WorkState.allCases.filter { kind in tasks.contains { $0.state == kind } }
        return GeometryReader { bounds in
            let count = CGFloat(min(states.count, compact ? 2 : 3))
            let width = (bounds.size.width - 14 * (count - 1)) / count
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(states, id: \.rawValue) { kind in
                        let rows = tasks.filter { $0.state == kind }
                        VStack(alignment: .leading, spacing: 12) {
                            FactoryHeading(title: kind.label, count: rows.count, color: kind.ink)
                                .padding(.horizontal, 3)
                            ScrollView {
                                LazyVStack(spacing: 10) {
                                    ForEach(rows) { item in
                                        FactoryJob(state: state, item: item, detailed: true).padding(12)
                                            .surfaceCard(radius: 10)
                                    }
                                }.padding(.bottom, 18)
                            }.scrollBounceBehavior(.basedOnSize)
                        }.padding(10).frame(width: width, height: bounds.size.height - 12)
                            .insetWell(radius: 12, color: Theme.inset)
                    }
                }
            }.scrollBounceBehavior(.basedOnSize).controlID("factory-columns")
        }
    }
}

private struct PaceLine: View {
    let stats: FactoryStats
    var body: some View {
        let elapsed = stats.averageSeconds.map(FactoryStyle.elapsed) ?? "—"
        let rate = stats.reworkRate.map { String(format: "%.1f%%", $0 * 100) } ?? "—"
        HStack(spacing: 7) {
            Text("近 7 天搞定 \(stats.completed) 项").ui(12.5, .semibold)
            Text("·  平均耗时 \(elapsed)  ·  返工 \(rate)").ui(12, .regular, Theme.control)
            if stats.needsYou > 0 {
                Text("\(stats.needsYou) 等你拍板").ui(12, .medium, WorkState.needsYou.ink)
            }
        }.lineLimit(1)
    }
}

private struct EfficiencyStrip: View {
    let stats: FactoryStats
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        HStack(spacing: 12) {
            metric("近 7 天搞定", "\(stats.completed) 项", comparison, Theme.ink)
            metric("平均落地耗时", stats.averageSeconds.map(FactoryStyle.elapsed) ?? "—", "从开工到收工", Theme.ink)
            metric("返工占比", stats.reworkRate.map { String(format: "%.1f%%", $0 * 100) } ?? "—",
                   "近 7 天有 \(stats.reworked) 项返工", Theme.ink)
            metric("等你拍板", "\(stats.needsYou) 项", stats.needsYou > 0 ? "点开车间看看问题" : "眼下都安排好啦",
                   stats.needsYou > 0 ? WorkState.needsYou.ink : Theme.done)
        }
    }

    private var comparison: String {
        if let change = stats.change {
            return String(format: "较前 7 天 %+.0f%%", change * 100)
        }
        return "前 7 天暂无交付"
    }

    private func metric(_ name: String, _ value: String, _ detail: String, _ ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(name).ui(12, .medium, Theme.control).scrollTargetFrame(name)
            Text(value).ui(22, .semibold, ink).contentTransition(reduced ? .identity : .numericText())
                .animation(reduced ? nil : FactoryStyle.motion, value: value)
            Text(detail).ui(11.5, .regular, Theme.muted)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(14).surfaceCard()
    }
}

private struct Workshop: View {
    let state: DeliveryState
    let name: String
    let items: [WorkItem]
    let completed: Int
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let working = items.filter { $0.state == .working }
        let newest = items.max { $0.latest.date < $1.latest.date }
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(name).ui(14, .semibold).lineLimit(1).help(name)
                Spacer(minLength: 2)
                if let top = items.first { WorkStamp(state: state, item: top) }
            }
            HStack(spacing: 8) {
                if working.isEmpty, let newest {
                    ClientEmblem(client: newest.latest.client, size: 16)
                    Text(FactoryStyle.ago(newest.latest.date, now: state.now) + " 更新").ui(11.5, .medium, Theme.control)
                } else {
                    ForEach(WorkClient.allCases, id: \.rawValue) { client in
                        if working.contains(where: { $0.latest.client == client }) {
                            ClientEmblem(client: client, size: 16, live: true)
                        }
                    }
                    Text("\(working.count) 干活中").ui(11.5, .medium, Theme.control)
                }
                Spacer()
                Text("今日搞定 \(completed)").ui(11.5, .medium, Theme.done)
            }
            if let newest {
                Button { state.selected = newest.id } label: {
                    Text(newest.latest.note).ui(12.5, .regular, Theme.ink2).lineSpacing(3).lineLimit(2)
                        .frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).focusEffectDisabled().help(newest.latest.note)
            }
            Hairline()
            ForEach(items.prefix(expanded ? items.count : 2)) { item in
                FactoryJob(state: state, item: item)
            }
            if items.count > 2 {
                ActionButton(expanded ? "收起" : "还有 \(items.count - 2) 项", icon: expanded ? "chevron.up" : "chevron.down") {
                    expanded.toggle()
                }
            }
        }.padding(15).surfaceCard(edge: items.first?.state == .needsYou ? FactoryStyle.amberEdge : Theme.line)
            .animation(reduced ? nil : FactoryStyle.motion, value: expanded)
    }
}

private struct FactoryJob: View {
    let state: DeliveryState
    let item: WorkItem
    var detailed = false
    @State private var hover = false
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if detailed {
                HStack {
                    Text(item.project).ui(11.5, .medium, Theme.ink2).lineLimit(1)
                    Spacer(minLength: 2)
                    WorkStamp(state: state, item: item)
                }
            }
            HStack(spacing: 5) {
                Button { state.selected = item.id } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.title).ui(12.5, .medium, hover ? Theme.ink : Theme.ink2)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true).help(item.title)
                    }.frame(maxWidth: .infinity, minHeight: 27, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).focusEffectDisabled().controlID("factory-" + item.id)
                ConversationButtons(state: state, sources: item.sources, style: .compact, key: "factory-" + item.id)
                FinishButton(state: state, item: item, compact: true)
            }
            if detailed {
                Text(item.latest.headline).ui(12, .regular, Theme.control).lineLimit(3)
            }
            if detailed || item.state != .done { WorkMeter(event: item.latest) }
        }.onHover { hover = $0 }
    }
}
