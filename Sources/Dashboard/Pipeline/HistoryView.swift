import SwiftUI
import WorkbenchCore
import Instrument
import MenuPanel

struct HistoryView: View {
    @Bindable var state: DeliveryState

    var body: some View {
        let items = state.history
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                FactoryHeading(title: "已经交付", count: items.count)
                Spacer()
                WorkbenchTextField("搜索任务、成果或分支", text: $state.query,
                                   cancel: { state.query = "" }).frame(width: 250).controlID("history-search")
            }.padding(.horizontal, 20).frame(height: 58).ruled()
            if items.isEmpty {
                Notice(title: state.query.isEmpty ? "还没有交付记录" : "没找到匹配的交付",
                       detail: state.query.isEmpty ? "AI 收工打卡后，成果就会出现在这里。" : "可以换个关键词试试。")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(items) { item in
                            HStack(alignment: .top, spacing: 18) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(Display.date(item.latest.date, "yyyy/MM/dd")).ui(12, .medium, Theme.ink2)
                                    Text(Display.date(item.latest.date, "HH:mm")).ui(11.5, .regular, Theme.muted)
                                }.frame(width: 79, alignment: .leading)
                                ResultRow(state: state, item: item, key: "history")
                            }.padding(.vertical, 18).ruled()
                        }
                    }.padding(.horizontal, 20)
                }.scrollBounceBehavior(.basedOnSize)
            }
        }
    }
}

struct ResultRow: View {
    let state: DeliveryState
    let item: WorkItem
    let key: String
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Button { state.selected = item.id } label: {
                HStack(alignment: .top, spacing: 10) {
                    ClientLine(sources: item.sources, aligned: true)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            WorkListTitle(item: item)
                            if key == "digest" { WorkBadge(state: item.state) }
                        }.frame(minHeight: 20)
                        if !item.deliverable.isEmpty && item.deliverable != item.title {
                            Text(item.deliverable).ui(12.5, .medium, Theme.ink2).fixedSize(horizontal: false, vertical: true)
                        }
                        if item.latest.headline != item.deliverable && item.latest.headline != item.title {
                            Text(item.latest.headline).ui(12.5, .regular, Theme.control)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if key == "history" {
                            let context = [item.project, FactoryStyle.elapsed(item.elapsed), item.reworked ? "有返工" : "", item.latest.mr]
                            Text(context.filter { !$0.isEmpty }.joined(separator: "  ·  ")).ui(11.5, .regular, Theme.muted)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).focusEffectDisabled().controlID(key + "-" + item.id)
            ConversationButtons(state: state, sources: item.sources, key: key + "-" + item.id)
        }
    }
}
