import SwiftUI
import Instrument
import WorkbenchCore

struct DigestView: View {
    private static let periods = DigestWindow.supportedHours.map { "近 \($0)h" } + ["今日", "本周", "本月"]
    @Bindable var state: DeliveryState
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let window = state.summaryWindow
        let items = state.data.summary(window, project: state.project)
        let done = items.count { $0.state == .done }
        let asks = items.count { $0.state == .needsYou }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                InsetSeg(items: Self.periods,
                         selected: Binding(get: { state.period }, set: { state.period = $0; state.offset = 0 }))
                Spacer(minLength: 8)
                if window.rollingHours == nil {
                    ActionButton("", icon: "chevron.left", action: state.retreatSummary)
                        .disabled(!state.canRetreatSummary).controlLabel("上一期")
                    Text(window.title()).ui(12.5, .medium).fixedSize()
                    ActionButton("", icon: "chevron.right", action: state.advanceSummary)
                        .disabled(!window.canAdvance).controlLabel("下一期")
                }
            }.padding(.horizontal, 20).frame(height: 58).ruled()
            if items.isEmpty {
                Notice(title: "这段时间还没有打卡", detail: "换个时段看看吧。")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        Text("共 \(items.count) 项任务，搞定 \(done) 项，\(asks) 项等你拍板。").ui(15, .semibold)
                        ForEach(groups(items), id: \.self) { name in
                            let group = items.filter { $0.project == name }
                            VStack(alignment: .leading, spacing: 14) {
                                FactoryHeading(title: name, count: group.count, color: Theme.ink2)
                                ForEach(group) { item in
                                    Hairline()
                                    ResultRow(state: state, item: item, key: "digest")
                                }
                            }.padding(16).surfaceCard()
                        }
                    }.padding(20)
                }.scrollBounceBehavior(.basedOnSize).id(window.key)
            }
        }.animation(reduced ? nil : FactoryStyle.motion, value: window.key)
    }

    private func groups(_ items: [WorkItem]) -> [String] {
        var names = [String]()
        for item in items where !names.contains(item.project) { names.append(item.project) }
        return names
    }
}
