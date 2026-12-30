import SwiftUI
import MenuPanel

struct StatsStrip: View {
    struct Item {
        let value, label, caption, detail: String
        var tone = Theme.control
    }
    let items: [Item]
    @Binding var selected: Int
    @Environment(\.tourShowcasing) private var demo

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                let item = items[i]
                Button { selected = i } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.value).ui(20, .semibold).tracking(-0.2)
                            .contentTransition(demo ? .numericText() : .identity)
                        Text(item.label).ui(11, .semibold, Theme.control).tracking(0.44)
                        Text(item.caption).ui(11, .regular, item.tone).fixedSize()
                    }.padding(.horizontal, 14).padding(.vertical, demo ? 5 : 11)
                        .frame(maxWidth: .infinity, minHeight: demo ? 70 : 84, alignment: .leading)
                        .contentShape(Rectangle())
                        .overlay(alignment: .bottom) { if selected == i { Theme.graphite.frame(height: 1.5).padding(.bottom, Theme.pixel) } }
                }.buttonStyle(.plain).focusEffectDisabled().help(item.detail).controlLabel(item.label)
                    .accessibilityAddTraits(i == selected ? [.isSelected] : [])
                    .overlay(alignment: .trailing) { if i + 1 < items.count { Hairline(axis: .vertical) } }
            }
        }.surfaceCard(edge: demo ? .clear : Theme.line)
    }
}

struct StackedBarChart: View {
    struct Bucket {
        let label: String
        let base, cap: Double
        var predicted: Double = 0
        var detail: String = ""
        var total: Double { base + cap + predicted }
    }
    let buckets: [Bucket]
    var format: (Double) -> String = { Display.count($0) }
    var externalHover: Int?
    @State private var pointer: Int?
    private var hover: Int? { externalHover ?? pointer }
    private var peak: Double { buckets.map(\.total).max() ?? 0 }

    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { geo in
                let step = geo.size.width / CGFloat(max(1, buckets.count))
                let gap = min(3, step * 0.16)
                Canvas { context, size in
                    let scale = size.height / max(0.000001, peak)
                    for (i, item) in buckets.enumerated() {
                        let x = CGFloat(i) * step
                        if i == hover {
                            context.fill(Path(CGRect(x: x, y: 0, width: step, height: size.height)), with: .color(Theme.pill))
                        }
                        guard item.total > 0 else { continue }
                        let width = step - gap, height = item.total * scale
                        let bounds = CGRect(x: x + gap / 2, y: size.height - height, width: width, height: height)
                        let curve = min(Theme.barRadius, min(height, width / 2))
                        var part = context
                        part.clip(to: UnevenRoundedRectangle(topLeadingRadius: curve, topTrailingRadius: curve).path(in: bounds))
                        var bottom = size.height
                        for (value, alpha) in [(item.base, 0.32), (item.cap, 1.0), (item.predicted, 0.10)] where value > 0 {
                            let h = value * scale
                            bottom -= h
                            let rect = CGRect(x: bounds.minX, y: bottom, width: width, height: h)
                            part.fill(Path(rect), with: .color(Theme.graphite.opacity(alpha)))
                        }
                    }
                }.scrub("bars", size: geo.size) {
                    pointer = ChartScrub.column($0, width: geo.size.width, count: buckets.count)
                }
                if let hover, buckets.indices.contains(hover) {
                    let item = buckets[hover]
                    let x = (CGFloat(hover) + 0.5) * step
                    let span = min(278, geo.size.width)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.label + "  " + format(item.total)).ui(12, .semibold)
                        if !item.detail.isEmpty { Text(item.detail).ui(11, .regular, Theme.control) }
                    }.padding(8).frame(width: span, alignment: .leading).surfaceCard(radius: 8)
                        .position(x: ChartScrub.callout(x, width: geo.size.width, span: span), y: geo.size.height / 2)
                        .allowsHitTesting(false)
                }
            }.frame(height: 82).ruled().tourCue(.chart)
            HStack(spacing: 0) {
                let all = buckets.count <= 8
                let ticks = all ? buckets.count : 6
                ForEach(0..<ticks, id: \.self) { tick in
                    if tick > 0 && !all { Spacer() }
                    let index = (tick * (buckets.count - 1) + (ticks - 1) / 2) / max(1, ticks - 1)
                    Text(buckets[index].label).frame(maxWidth: all ? .infinity : nil)
                }
            }.ui(10.5, .regular, Theme.muted)
                .overlay {
                    if let hover, buckets.indices.contains(hover) {
                        let item = buckets[hover]
                        Text([item.label, format(item.total), item.detail.replacingOccurrences(of: "\n", with: " · ")]
                            .filter { !$0.isEmpty }.joined(separator: " · ")).ui(11, .medium, Theme.ink2)
                            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.canvas)
                            .controlID("readout-bars")
                    }
                }
        }.accessibilityElement(children: .combine)
            .accessibilityLabel("峰值 " + format(peak))
    }
}

struct AlignedBarRow: View {
    let brand: BrandLogos?
    let title: String
    let caption: String
    let fraction: Double
    let quantity: String
    let amount: String
    var tone = Theme.done
    var height: CGFloat = 56
    @State private var hover = false

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let brand { BrandSymbol(brand: brand) }
                else { Image(systemName: "chart.bar").foregroundStyle(Theme.control) }
            }.frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: height < 40 ? 1 : 3) {
                Text(title).ui(13, .medium)
                if !caption.isEmpty { Text(caption).ui(11.5, .regular, Theme.control) }
            }.fixedSize(horizontal: false, vertical: true).frame(width: 220, alignment: .leading)
            ShareBar(fraction: fraction)
            Text(quantity).ui(12.5, .semibold).frame(width: 96, alignment: .trailing)
            Text(amount).ui(12, .medium, tone).frame(width: 92, alignment: .trailing)
        }.padding(.horizontal, 14).padding(.vertical, height < 56 ? 0 : 9).frame(minHeight: height)
            .background(hover ? Theme.inset : Color.clear).contentShape(Rectangle())
            .onHover { hover = $0 }.ruled()
    }
}

struct ShareBar: View {
    let fraction: Double
    var color = Theme.graphite.opacity(0.68)
    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.pill)
                Capsule().fill(color).frame(width: proxy.size.width * min(1, max(0, fraction)))
            }
        }.frame(height: 4)
    }
}

struct QuotaBar: View {
    let remaining: Double
    let elapsed: Double?
    var flexible = false

    var body: some View {
        let tone = Color(nsColor: Daylight.quota(remaining, elapsed: elapsed))
        ShareBar(fraction: remaining / 100, color: tone)
            .frame(width: flexible ? nil : 96).padding(.vertical, 2)
            .overlay {
                if let elapsed {
                    GeometryReader { proxy in
                        Theme.muted.frame(width: Theme.pixel, height: 8)
                            .offset(x: (elapsed * (proxy.size.width - Theme.pixel) * 2).rounded() / 2)
                    }
                }
            }.accessibilityLabel("剩余 " + Display.percent(remaining))
    }
}
