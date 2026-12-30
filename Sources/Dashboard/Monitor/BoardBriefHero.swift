import SwiftUI

struct BoardBriefModel {
    enum Priority: String, CaseIterable {
        case p0 = "P0", p1 = "P1", p2 = "P2"

        var label: String {
            switch self {
            case .p0: "线上高危"
            case .p1: "代码隐患"
            case .p2: "体验优化"
            }
        }

        var tone: Color {
            switch self {
            case .p0: Theme.destructive
            case .p1: Theme.waiting
            case .p2: Theme.merged
            }
        }
    }

    struct Row: Identifiable {
        let id: String
        let priority: Priority
        let title: String
        let environment: String
        let route: String
        var production = false
    }

    let summary: String
    let rows: [Row]
    let verified: Int
}

struct BoardBriefHero: View {
    let model: BoardBriefModel
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 15) {
                SpriteView(size: 36, poster: 0)
                VStack(alignment: .leading, spacing: 5) {
                    Text("每日简报").ui(20, .semibold)
                    Text(model.summary).ui(12.5, .regular, Theme.control)
                        .fixedSize(horizontal: false, vertical: true)
                        .controlID("board-brief-summary")
                }
            }
            BoardWrap(spacing: 10) {
                ForEach(BoardBriefModel.Priority.allCases, id: \.rawValue) { priority in
                    let count = model.rows.count { $0.priority == priority }
                    badge(count, priority.label, priority.tone)
                        .controlID("board-brief-count-" + priority.rawValue)
                }
                badge(model.verified, "昨日修复已核实", BoardPalette.sage)
                    .controlID("board-brief-verified")
            }
            if let first = model.rows.first {
                VStack(spacing: 0) {
                    Hairline()
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(model.rows) { row in
                                if row.id != first.id { Hairline() }
                                BoardBriefRow(row: row) { open(row.id) }
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: 320).fixedSize(horizontal: false, vertical: true)
                    Hairline()
                }
                ActionButton("进入轮盘审阅", kind: .primary, tint: Theme.ink, height: 32, radius: 8) { open(first.id) }
                    .controlID("board-brief-enter")
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                Hairline()
                Text("今天没有待审阅的项目").ui(13, .regular, Theme.control)
            }
        }
        .padding(24).frame(maxWidth: 780, alignment: .leading)
        .surfaceCard(radius: 16)
        .controlID("board-brief-hero")
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func badge(_ count: Int, _ label: String, _ tone: Color) -> some View {
        HStack(spacing: 5) {
            Text("\(count)").ui(14, .semibold, tone)
            Text(label).ui(12.5, .medium, tone)
        }
        .padding(.horizontal, 12).frame(height: 31)
        .background(tone.opacity(0.09), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

private struct BoardBriefRow: View {
    let row: BoardBriefModel.Row
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(row.priority.rawValue).ui(12.5, .semibold, row.priority.tone)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    Text(row.title).ui(14, .medium).fixedSize()
                    Spacer(minLength: 0)
                    HStack(spacing: 7) { labels }.fixedSize()
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text(row.title).ui(14, .medium).fixedSize(horizontal: false, vertical: true)
                    BoardWrap { labels }
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .insetWell(radius: Theme.rowRadius, color: hover ? Theme.inset : .clear)
        .contentShape(Rectangle()).onHover { hover = $0 }.onTapGesture(perform: open)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
        .controlID("board-brief-" + row.id)
    }

    @ViewBuilder private var labels: some View {
        if !row.environment.isEmpty { label(row.environment) }
        if !row.route.isEmpty { label(row.route) }
        if row.production { label("含线上动作", tone: Theme.waiting) }
    }

    private func label(_ text: String, tone: Color = Theme.ink2) -> some View {
        Text(text).ui(11.5, .regular, tone)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(tone.opacity(0.06), in: Capsule())
    }
}
