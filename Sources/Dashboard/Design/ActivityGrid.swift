import SwiftUI

struct ActivityGrid: View {
    let name: String
    let start: Int
    let levels: [Int]
    let cursor: ChartCursor

    var body: some View {
        let monday = start - (start + 3) % 7
        let offset = monday - start
        let columns = max(1, (levels.count - offset + 6) / 7)
        return HStack(spacing: 6) {
            VStack(spacing: 0) {
                Text("一")
                Spacer()
                Text("四")
                Spacer()
                Text("日")
            }.ui(10, .regular, Theme.control)
            GeometryReader { geo in
                let cell = CGSize(width: geo.size.width / CGFloat(columns), height: geo.size.height / 7)
                let dayAt: (CGPoint) -> Int? = { point in
                    guard let week = ChartScrub.column(point, width: geo.size.width, count: columns),
                          cell.height > 0 else { return nil }
                    let i = week * 7 + min(6, max(0, Int(point.y / cell.height))) + offset
                    return levels.indices.contains(i) ? start + i : nil
                }
                Canvas { context, _ in
                    for week in 0..<columns {
                        for weekday in 0..<7 {
                            let i = week * 7 + weekday + offset
                            guard levels.indices.contains(i) else { continue }
                            let rect = CGRect(x: CGFloat(week) * cell.width, y: CGFloat(weekday) * cell.height,
                                              width: max(1, cell.width - 2), height: max(1, cell.height - 2))
                            context.fill(Path(roundedRect: rect, cornerRadius: 2),
                                         with: .color(Theme.heat[levels[i]]))
                        }
                    }
                }.overlay {
                    CursorLayer(cursor: cursor) { selection in
                        if let selection, levels.indices.contains(selection - start) {
                            let slot = selection - monday
                            RoundedRectangle(cornerRadius: 2).fill(Theme.ink)
                                .frame(width: max(1, cell.width - 2), height: max(1, cell.height - 2))
                                .position(x: (CGFloat(slot / 7) + 0.5) * cell.width - 1,
                                          y: (CGFloat(slot % 7) + 0.5) * cell.height - 1)
                        }
                    }.allowsHitTesting(false)
                }.scrub(name, size: geo.size, click: { cursor.toggle(dayAt($0)) }) {
                    cursor.move($0.flatMap(dayAt))
                }
            }
        }
    }
}
