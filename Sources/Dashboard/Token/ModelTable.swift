import SwiftUI
import WorkbenchCore
import MenuPanel

struct ModelTable: View {
    @Bindable var state: TokenState
    let rowHeight: CGFloat?
    private let limit = 6

    var body: some View {
        let rows = state.details
        let pages = (rows.count + limit - 1) / limit
        let page = min(state.detailsPage, max(0, pages - 1))
        let summary = state.detailMode == .summary
        let start = summary || state.detailsExpanded ? 0 : page * limit
        let end = state.detailsExpanded ? rows.count : min(rows.count, start + limit)
        let shares = Self.shares(rows)
        let metric = switch state.detailMetric {
        case .tokens: "用量"
        case .calls: "调用"
        case .cost: "费用"
        }
        LazyVStack(spacing: 0) {
            ForEach(start..<end, id: \.self) { index in
                let item = rows[index]
                let row = item.amount
                let period = item.period.isEmpty ? "区间" : item.period
                AlignedBarRow(brand: BrandLogos.model(item.name) ?? BrandLogos.vendor(item.vendor),
                              title: item.name, caption: caption(item), fraction: shares[index],
                              quantity: state.count(row.tokens), amount: Metric.cost.formatted(row, fx: state.fx),
                              height: rowHeight ?? 56)
                    .scrollTargetFrame("token-model-" + item.name)
                    .help("""
                    \(item.name) · \(item.vendor)
                    \(row.tokens.formatted()) Token · \(row.calls.formatted()) 次调用
                    \(period) \(metric)占比 \(Display.percent(shares[index] * 100))
                    """)
            }
        }
        if rows.isEmpty { Notice(title: "所选范围没有模型记录") }
        if rowHeight == nil && rows.count > limit {
            HStack(spacing: 8) {
                if !summary && !state.detailsExpanded {
                    ActionButton("上一页") { state.detailsPage = page - 1 }.disabled(page == 0)
                    Text("\(page + 1) / \(pages)").ui(11.5, .regular, Theme.control)
                    ActionButton("下一页") { state.detailsPage = page + 1 }.disabled(page + 1 >= pages)
                }
                let more = summary ? "显示其余 \(rows.count - limit) 个模型 ⌄" : "展开全部 ⌄"
                ActionButton(state.detailsExpanded ? "收起 ⌃" : more) {
                    state.detailsPage = 0
                    state.detailsExpanded.toggle()
                }
            }.frame(height: 36)
        }
    }

    // The matrix groups models by period. A page can cut across two days or months.
    static func shares(_ rows: [ModelDetail]) -> [Double] {
        var remaining = rows[...]
        var result = [Double]()
        result.reserveCapacity(rows.count)
        while let first = remaining.first {
            let group = remaining.prefix { $0.period == first.period }
            let total = group.reduce(0.0) { $0 + $1.value }
            for item in group { result.append(total > 0 ? item.value / total : 0) }
            remaining = remaining.dropFirst(group.count)
        }
        return result
    }

    private func caption(_ item: ModelDetail) -> String {
        let vendor = switch item.vendor {
        case "月之暗面 Moonshot": "Moonshot"
        case "阿里巴巴 Qwen": "Qwen"
        default: item.vendor
        }
        let calls = "\(item.amount.calls.formatted()) 次"
        var words = state.detailMode == .summary ? [calls, vendor] : [item.period, calls]
        if let hit = item.amount.hitRate { words.append(String(format: "命中 %.1f%%", hit * 100)) }
        return words.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension BrandLogos {
    static func vendor(_ name: String) -> Self? {
        switch name.lowercased() {
        case "智谱", "智谱 ai", "zhipu", "zhipu ai": .zhipu
        case "月之暗面", "月之暗面 moonshot", "moonshot ai": .moonshot
        case "阿里", "阿里巴巴 qwen", "alibaba", "通义千问": .qwen
        case "xai": .grok
        default: model(name)
        }
    }
}
